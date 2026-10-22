import SwiftUI
import MessageUI
#if os(iOS)
import CloudKit
#endif

// NOTE: Top-level SettingsView removed — replaced by ProfileTabView.swift
// All sub-views (DiveModeSettingsView, ProfileSettingsView, etc.) remain below.

// MARK: - Shared "Settings Saved" Toast

/// A reusable toast that briefly shows a "Settings saved" capsule at the top.
struct SettingsSavedToast: ViewModifier {
    @Binding var isShowing: Bool
    /// v2.0 (감사): 문구를 주입 가능하게. 종전에는 "settings.saved" 고정이라
    ///   동기화처럼 저장이 아닌 동작에는 재사용할 수 없었다(기본값은 그대로).
    var messageKey: String = "settings.saved"

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if isShowing {
                HStack(spacing: DiveSpacing.sm) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(DiveColors.statEmerald)
                    Text(messageKey.localized)
                        .font(DiveTypography.Phone.label)
                        .foregroundColor(.white)
                }
                .padding(.horizontal, DiveSpacing.md)
                .padding(.vertical, DiveSpacing.sm)
                .background(.black.opacity(0.75))
                .clipShape(Capsule())
                .padding(.top, DiveSpacing.sm)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }
}

extension View {
    /// Attach a "Settings saved" toast overlay controlled by a Bool binding.
    func settingsSavedToast(isShowing: Binding<Bool>, messageKey: String = "settings.saved") -> some View {
        modifier(SettingsSavedToast(isShowing: isShowing, messageKey: messageKey))
    }
}

// MARK: - P1: Native grouped-List helpers

extension View {
    /// 커스텀 카드/컨트롤을 네이티브 List 행에 끼워 넣을 때 쓰는 공통 행 스타일.
    /// 셀 기본 패딩/구분선/배경을 제거해 기존 glassCard 룩을 그대로 유지한다.
    func diveListRow() -> some View {
        self
            .listRowInsets(EdgeInsets(top: DiveSpacing.xs, leading: DiveSpacing.lg,
                                      bottom: DiveSpacing.xs, trailing: DiveSpacing.lg))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

/// grouped List 섹션 헤더 — P0 정책: 문장 케이스(대문자화/트래킹 제거, 안전 배지만 대문자).
@ViewBuilder
func listSectionHeader(_ title: String) -> some View {
    Text(title)
        .font(DiveTypography.Phone.sectionHeader)
        .foregroundColor(DiveColors.iphoneLabelTertiary)
}

/// Trigger a saved toast: flip the bool on, then off after ~1.2s.
@MainActor
func triggerSavedToast(_ binding: Binding<Bool>) {
    withAnimation(.easeInOut(duration: 0.2)) {
        binding.wrappedValue = true
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
        withAnimation(.easeInOut(duration: 0.25)) {
            binding.wrappedValue = false
        }
    }
}

// MARK: - Dive Mode Settings (Unified)

struct DiveModeSettingsView: View {
    @ObservedObject var vm: iPhoneDiveViewModel
    /// 2.2 (오너 결정 §15): 페어링된 워치의 수심 능력 — 스쿠버를 제공하지 않는 워치면 스쿠버 칩을 막고 이유를 적는다.
    @ObservedObject private var connectivity = WatchConnectivityManager.shared
    @State private var o2Percent: Double = 32
    @State private var isAdvancedExpanded: Bool = false
    @State private var showPPO2WorkingInfo: Bool = false
    @State private var showPPO2DecoInfo: Bool = false
    // v3.3: PPO₂ 위험 값 확인 alert
    @State private var showPPO2DiveDangerAlert: Bool = false
    @State private var pendingPPO2Dive: Double = 1.40
    @State private var showSavedToast: Bool = false


    var body: some View {
        // P1: 네이티브 grouped List 관용구로 전환. 커스텀 카드/스테퍼/칩은
        //     섹션 콘텐츠로 그대로 삽입(바인딩/동작 변경 없음) + listRow 배경 투명 처리.
        List {
            // ── v1.2: 다이빙 모드 선택 (스쿠버 / 프리다이빙) ──
            Section {
                diveModeSection.diveListRow()
            } header: {
                listSectionHeader("dive_mode.auto_start".localized)
            }

            // ── v1.2: 프리다이빙 종목 (프리다이빙 모드일 때만) ──
            if vm.settings.diveMode == .freedive {
                Section {
                    freediveDisciplineSection.diveListRow()
                } header: {
                    listSectionHeader("freedive.discipline.title".localized)
                }

                // ── v1.2: 프리다이빙 목표·알람 (종목별) ──
                Section {
                    freediveSettingsSection.diveListRow()
                } header: {
                    listSectionHeader("freedive.set.header".localized)
                }

                // ── 2.2: 프리다이빙 정보 알림(기본 OFF) — FreediveAlertSettingsView.swift ──
                Section {
                    FreediveAlertSettingsSection(vm: vm).diveListRow()
                } header: {
                    listSectionHeader("freedive.alerts.header".localized)
                }
            }

            // ── 해수/담수 선택 (공통 — 수심 측정 정확도) ──
            Section {
                waterTypeSection.diveListRow()
            } header: {
                listSectionHeader("water_type.title".localized)
            }

            // ── 스쿠버 전용 설정 (프리다이빙에선 가스/탱크/감압/PPO₂ 무의미하므로 숨김) ──
            if vm.settings.diveMode == .scuba {
                Section {
                    basicSettingsSection.diveListRow()
                } header: {
                    listSectionHeader("settings.basic".localized)
                }

                Section {
                    advancedSettingsSection.diveListRow()
                }

                Section {
                    scubaAlarmsSection.diveListRow()
                } header: {
                    listSectionHeader("settings.alarms".localized)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .navigationTitle(Text("settings.dive_settings".localized))
        .navigationBarTitleDisplayMode(.inline)
        // v1.2 P2 fix: PPO₂ 위험 알럿/정보 시트를 List 레벨에 부착 (행 내부 부착 시 미표시 위험 — 안전 알럿)
        .alert("alert.ppo2_toxicity.title".localized, isPresented: $showPPO2DiveDangerAlert) {
            Button("common.cancel".localized, role: .cancel) { }
            Button("common.i_understand".localized, role: .destructive) {
                vm.settings.ppO2Dive = pendingPPO2Dive
                vm.saveSettings()
            }
        } message: {
            Text("alert.ppo2_dive.body".localized)
        }
        .sheet(isPresented: $showPPO2WorkingInfo) {
            ppo2InfoSheet(
                title: "conservative.ppo2_dive".localized,
                body: "ppo2.working_info".localized
            )
        }
        .sheet(isPresented: $showPPO2DecoInfo) {
            ppo2InfoSheet(
                title: "conservative.ppo2_deco".localized,
                body: "ppo2.deco_info".localized
            )
        }
        .settingsSavedToast(isShowing: $showSavedToast)
        .onAppear {
            o2Percent = Double(vm.tankConfig.oxygenPercent)
            // v1.2 (2026-06 정밀): 게이트 OFF인데 영속값(베타 잔류)이 .freedive면 .scuba로 coerce.
            //   → 이후 iPhone이 워치로 .freedive를 push하지 않게 만든다(stale push 경로 차단).
            //   워치 수신 clamp가 최종 방어이지만, 소스(iPhone)도 정리해 양쪽 영속 일관성 확보.
            if !AppConfig.freediveEnabled && vm.settings.diveMode == .freedive {
                vm.settings.diveMode = .scuba
                vm.saveSettings()
            }
        }
    }

    // MARK: - Basic Settings (기본 설정)

    @ViewBuilder
    private var basicSettingsSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            // Gas Selection (Air / Nitrox)
            HStack(spacing: DiveSpacing.sm) {
                gasChipButton(
                    label: "gas.air".localized,
                    icon: "wind",
                    isSelected: vm.tankConfig.tankType == .air
                ) {
                    vm.tankConfig.tankType = .air
                    vm.tankConfig.oxygenPercent = 21
                    o2Percent = 21
                    vm.saveTankConfig()
                }

                gasChipButton(
                    label: "gas.nitrox".localized,
                    icon: "atom",
                    isSelected: vm.tankConfig.tankType == .nitrox
                ) {
                    vm.tankConfig.tankType = .nitrox
                    if vm.tankConfig.oxygenPercent <= 21 {
                        vm.tankConfig.oxygenPercent = 32
                        o2Percent = 32
                    }
                    vm.saveTankConfig()
                }
            }

            // Nitrox O₂% + MOD
            if vm.tankConfig.tankType == .nitrox {
                VStack(spacing: DiveSpacing.md) {
                    HStack {
                        Text("tank.o2_concentration".localized)
                            .font(DiveTypography.Phone.body)
                            .foregroundColor(DiveColors.iphoneLabelPrimary)
                        Spacer()
                        Text("EAN\(vm.tankConfig.oxygenPercent)")
                            .font(DiveTypography.Phone.unitLarge)
                            .monospacedDigit()
                            .foregroundColor(DiveColors.depthAdaptive)
                    }

                    Stepper(value: $o2Percent, in: 22...40, step: 1) {
                        Text("O₂")
                            .font(DiveTypography.Phone.body)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                    }
                    .onChange(of: o2Percent) { _, newValue in
                        vm.tankConfig.oxygenPercent = Int(newValue)
                        vm.saveTankConfig()
                    }

                    HStack {
                        Text("tank.mod".localized)
                            .font(DiveTypography.Phone.body)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                        Spacer()
                        // v2.1 (2026-09-22, 전체 점검): MOD는 **내림**으로 적는다 — 반올림은 한계보다 깊은 값을 적었다(EAN32 @1.4: 110.7 ft → '111 ft').
                        //   플래너의 캡션·판정과 같은 함수(PlannerMODLimit)라 두 화면의 MOD가 같다.
                        Text("\(UnitConversion.formatDepth(PlannerMODLimit.limitMeters(modMeters: calculateMOD(), unit: vm.settings.depthUnit), unit: vm.settings.depthUnit)) (PPO₂ \(UnitConversion.decimal(vm.settings.ppO2Dive, fractionDigits: 2)))")
                            .font(DiveTypography.Phone.unitSmall)
                            .monospacedDigit()
                            .foregroundColor(DiveColors.statAmber)
                    }
                }
                .glassCard()
            }

            // Tank Volume
            VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                Stepper(value: $vm.tankConfig.volumeLiters, in: 6.0...18.0, step: 0.5) {
                    HStack {
                        Text("tank.volume".localized)
                            .font(DiveTypography.Phone.body)
                            .foregroundColor(DiveColors.iphoneLabelPrimary)
                        Spacer()
                        Text("\(UnitConversion.decimal(vm.tankConfig.volumeLiters, fractionDigits: 1)) L")
                            .font(DiveTypography.Phone.unitLarge)
                            .foregroundColor(DiveColors.depthAdaptive)
                    }
                }
                .onChange(of: vm.tankConfig.volumeLiters) { vm.saveTankConfig() }
            }
            .glassCard()

            // Start Pressure
            VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                Stepper(value: $vm.tankConfig.startBar, in: 100...300, step: 10) {
                    HStack {
                        Text("tank.start_pressure".localized)
                            .font(DiveTypography.Phone.body)
                            .foregroundColor(DiveColors.iphoneLabelPrimary)
                        Spacer()
                        Text(String(format: "%.0f bar", vm.tankConfig.startBar))
                            .font(DiveTypography.Phone.unitLarge)
                            .foregroundColor(DiveColors.depthAdaptive)
                    }
                }
                .onChange(of: vm.tankConfig.startBar) { vm.saveTankConfig() }
            }
            .glassCard()
        }
    }

    // MARK: - Advanced Settings (고급 설정 — 접기/펼치기)

    @ViewBuilder
    private var advancedSettingsSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            // 접기/펼치기 헤더
            Button {
                withAnimation(.easeInOut(duration: 0.25)) {
                    isAdvancedExpanded.toggle()
                }
            } label: {
                HStack {
                    listSectionHeader("settings.advanced".localized)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                        .rotationEffect(.degrees(isAdvancedExpanded ? 90 : 0))
                        .animation(.easeInOut(duration: 0.25), value: isAdvancedExpanded)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isAdvancedExpanded {
                // GF Algorithm — Radio-style 카드 리스트
                gfPresetCards

                // PPO₂ Working + ℹ️
                ppo2WorkingSection

                // PPO₂ Deco + ℹ️
                ppo2DecoSection
            }
        }
    }

    // MARK: - GF Preset Cards

    private var gfPresetCards: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            // v5 r (2026-05-29): GF 용어 설명 — 초보자도 이해할 수 있게
            HStack(alignment: .top, spacing: DiveSpacing.sm) {
                Image(systemName: "info.circle")
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.statCyan)
                Text("settings.gf_explainer".localized)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, DiveSpacing.xxs)
            // 순서: 보수적(high) → 표준(normal) → 공격적(low) — safest first
            ForEach([ConservativeLevel.high, .normal, .low], id: \.self) { level in
                gfPresetCard(level: level)
            }
        }
    }

    private func gfPresetCard(level: ConservativeLevel) -> some View {
        let isSelected = vm.settings.conservativeLevel == level

        return Button {
            vm.settings.conservativeLevel = level
            vm.saveSettings()
        } label: {
            HStack(spacing: DiveSpacing.md) {
                // Icon badge
                ZStack {
                    RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                        .fill(isSelected ? DiveColors.depthAdaptive.opacity(0.2) : DiveColors.iphoneCard)
                        .frame(width: 44, height: 44)
                    Image(systemName: level.iconName)
                        .font(.body)
                        .foregroundColor(isSelected ? DiveColors.depthAdaptive : DiveColors.iphoneLabelSecondary)
                }

                // Label + GF values + description
                VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                    Text(level.localizedLabel)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(isSelected ? DiveColors.iphoneLabelPrimary : DiveColors.iphoneLabelSecondary)

                    Text("GF \(level.gfDisplayString)")
                        .font(DiveTypography.Phone.unitSmall)
                        .monospacedDigit()
                        .foregroundColor(isSelected ? DiveColors.depthAdaptive : DiveColors.iphoneLabelTertiary)

                    // v2.1 (2026-09-22, 전체 점검): 설명은 'GF xx/yy ·' 옆이 아니라 자기 줄에, 줄 수 제한 없이.
                    //   종전 HStack + lineLimit(2)에서는 설명이 받는 폭이 402pt 화면에서 약 101–151pt라
                    //   기본 선택인 '표준'의 설명(en 312pt)부터 거의 모든 로케일에서 말줄임으로 잘렸다 —
                    //   감압 보수성을 고르는 근거 문구다.
                    Text(level.localizedDescription)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                // Checkmark
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundColor(DiveColors.depthAdaptive)
                }
            }
            .padding(DiveSpacing.lg)
            .background(isSelected ? DiveColors.depthAdaptive.opacity(0.08) : DiveColors.iphoneCard)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                    .stroke(isSelected ? DiveColors.depthAdaptive : DiveColors.iphoneCardBorder, lineWidth: isSelected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])   // v2.1 (전체 점검): 선택 상태를 VoiceOver에 전달
    }

    // MARK: - PPO₂ Working Section

    private var ppo2WorkingSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            HStack {
                Text("conservative.ppo2_dive".localized)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)

                Button {
                    showPPO2WorkingInfo = true
                } label: {
                    Image(systemName: "info.circle")
                        .font(.subheadline)
                        .foregroundColor(DiveColors.depthAdaptive)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                // v2.1 (2026-09-22, 전체 점검): 이 블록은 List 행 **하나**다. 스타일 없는(automatic) 버튼이 행에
                //   있으면 행 전체가 탭 대상이 되어 설명 문구나 카드 사이 여백을 탭해도 두 ⓘ 버튼이 함께 발화했다
                //   (시트 두 개가 동시에 뜨려다 하나가 거부된다). 같은 행의 다른 버튼처럼 스타일을 명시한다.
                .buttonStyle(.borderless)
                // v2.0 (감사): 이 화면의 info.circle 두 개가 이름이 없어 VoiceOver에서 완전히 같게 읽혔다.
                //   형제 Text와 별개 요소라 라벨을 물려받지 않는다 — 대상 설정명을 붙여 구분한다.
                .accessibilityLabel(Text("conservative.ppo2_dive".localized))
            }

            HStack(spacing: DiveSpacing.sm) {
                ForEach([1.30, 1.40, 1.50], id: \.self) { value in
                    ppo2ChipButton(
                        label: UnitConversion.decimal(value, fractionDigits: 2),
                        isSelected: vm.settings.ppO2Dive == value,
                        isDangerous: value >= 1.50
                    ) {
                        if value >= 1.50 {
                            pendingPPO2Dive = value
                            showPPO2DiveDangerAlert = true
                        } else {
                            vm.settings.ppO2Dive = value
                            vm.saveSettings()
                        }
                    }
                }
            }

            if vm.settings.ppO2Dive >= 1.50 {
                HStack(spacing: DiveSpacing.xs) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.ndlWarning)
                    Text("settings.ppo2.dive_warning".localized)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.ndlWarning)
                }
            }
        }
        .glassCard()
        // v1.2 P2 fix: PPO₂ 위험 알럿/시트는 List 행 내부가 아닌 화면(List) 레벨에 부착
        //   (행 재사용 시 presentation 미표시 가능 — 안전 알럿이라 body로 이동)
    }

    // MARK: - PPO₂ Deco Section

    private var ppo2DecoSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            HStack {
                Text("conservative.ppo2_deco".localized)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)

                Button {
                    showPPO2DecoInfo = true
                } label: {
                    Image(systemName: "info.circle")
                        .font(.subheadline)
                        .foregroundColor(DiveColors.depthAdaptive)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)   // v2.1 (전체 점검): 위와 같은 이유 — 행 전체 탭으로 발화하지 않게
                .accessibilityLabel(Text("conservative.ppo2_deco".localized))   // v2.0 (감사): 위와 같은 이유
            }

            HStack(spacing: DiveSpacing.sm) {
                ForEach([1.50, 1.60], id: \.self) { value in
                    ppo2ChipButton(
                        label: UnitConversion.decimal(value, fractionDigits: 2),
                        isSelected: vm.settings.ppO2Deco == value
                    ) {
                        vm.settings.ppO2Deco = value
                        vm.saveSettings()
                    }
                }
            }
        }
        .glassCard()
        // v1.2 P2 fix: 시트는 화면(List) 레벨에 부착 — body 참조
    }

    // MARK: - PPO₂ Info Sheet

    private func ppo2InfoSheet(title: String, body: String) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DiveSpacing.lg) {
                    HStack(spacing: DiveSpacing.sm) {
                        Image(systemName: "info.circle.fill")
                            .font(.title2)
                            .foregroundColor(DiveColors.depthAdaptive)
                        Text(title)
                            .font(DiveTypography.Phone.cardTitle)
                            .foregroundColor(DiveColors.iphoneLabelPrimary)
                    }

                    Text(body)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                        .lineSpacing(4)
                }
                .padding(DiveSpacing.xxl)
            }
            .background(DiveColors.iphoneBg.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("button.done".localized) {
                        showPPO2WorkingInfo = false
                        showPPO2DecoInfo = false
                    }
                    .foregroundColor(DiveColors.depthAdaptive)
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: - Scuba Alarms

    @ViewBuilder
    private var scubaAlarmsSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            alarmStepper(
                icon: "timer",
                label: "alarm.target_dive_time".localized,
                color: DiveColors.depthAdaptive,
                value: $vm.settings.targetDiveTime,
                range: 10...180,
                step: 5,
                format: { "\($0) \("unit.min".localized)" }
            )

            alarmStepper(
                icon: "arrow.down.circle",
                label: "alarm.target_depth".localized,
                color: DiveColors.maxDepth,
                value: $vm.settings.targetDepth,
                range: 5.0...100.0,
                // v1.1.7 (2026-09 감사): 값은 미터로 저장되는데 step이 항상 1.0(m)이라 피트 사용자는
                //   16 → 20 → 23 → 26 → 30 → 33 ft로 뛰어 20·25·30ft 같은 값에 절대 착지할 수 없었다.
                //   표시 단위 기준 1칸씩 움직이도록 step을 단위에 맞춘다(저장 단위는 미터 그대로).
                step: vm.settings.depthUnit == .feet ? UnitConversion.feetToMeters : 1.0,
                format: { UnitConversion.formatDepth($0, unit: vm.settings.depthUnit) }
            )

            alarmStepper(
                icon: "clock",
                label: "alarm.deco_time_remaining".localized,
                color: DiveColors.ndlWarning,
                value: $vm.settings.decoTimeRemaining,
                range: 1...30,
                step: 1,
                format: { "\($0) \("unit.min".localized)" }
            )

            alarmStepper(
                icon: "thermometer",
                label: "alarm.min_temperature".localized,
                color: DiveColors.temperatureNonSeries,   // Datum: 수온 글리프는 중립(ink.temp는 차트 선에만)
                value: $vm.settings.minTemperature,
                range: 0.0...35.0,
                // 같은 이유 — °F 사용자는 1°C(=1.8°F) 단위로 뛰어 홀수 °F 값에 착지할 수 없었다.
                step: vm.settings.temperatureUnit == .fahrenheit ? 5.0 / 9.0 : 1.0,
                format: { UnitConversion.formatTemp($0, unit: vm.settings.temperatureUnit) }
            )

            cnsCautionAlertToggle
        }
    }

    /// v2.2 (cns 레인, 오너 결정 2026-09-27 §3): CNS 80 % 사전 경고의 **진동·소리만** 끌 수 있다.
    ///   CNS 100 %(치명)에는 토글이 없다 — 시각 경고는 끌 수 없고 치명 햅틱은 항상 켜져 있다. 각주가 그 사실을 말한다.
    private var cnsCautionAlertToggle: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            Toggle(isOn: Binding(
                get: { vm.settings.cnsCautionAlertEnabled },
                set: { vm.settings.cnsCautionAlertEnabled = $0; vm.saveSettings() }
            )) {
                Text("alarm.cns_caution_alert".localized)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
            }
            Text("alarm.cns_caution_alert_note".localized)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .glassCard()
    }

    // MARK: - Water Type (해수/담수)

    @ViewBuilder
    // v1.2: 다이빙 모드 선택 (스쿠버 / 프리다이빙)
    private var diveModeSection: some View {
        // 2.2 (오너 결정 §15): 워치가 스쿠버를 제공하지 않는다고 보고했으면(Series 10/11 등 수심계 6 m 한계, 수심계 없음)
        //   스쿠버 칩을 고를 수 없게 하고 아래에 이유를 적는다. 이미 스쿠버로 저장돼 있으면 그 상태를 그대로 보이며 안내만 한다.
        //   모르면(보고 전) 막지 않는다 — 워치가 시작 지점에서 같은 게이트를 적용한다(WatchDepthCapability).
        let scubaBlocked = PairedWatchDepthCapability.blocksScubaSelection(connectivity.pairedWatchDepthCapability)
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            HStack(spacing: DiveSpacing.sm) {
                gasChipButton(
                    label: "dive_mode.scuba".localized,
                    icon: "water.waves",
                    isSelected: vm.settings.diveMode == .scuba
                ) {
                    guard !scubaBlocked else { return }
                    vm.settings.diveMode = .scuba
                    vm.saveSettings()
                }
                .opacity(scubaBlocked ? 0.45 : 1)
                .disabled(scubaBlocked)
                .accessibilityHint(scubaBlocked ? Text("dive_mode.scuba_unavailable_watch".localized) : Text(""))
                // v1.2 (2026-06 정밀): 프리다이브 게이트 OFF면 칩 숨김(검증 전 비노출).
                //   ON 전환 시 칩 복귀 → 선택 시 정상 동작. 워치 effectiveDiveMode + 수신 clamp가
                //   하드 안전 경계이고, 이건 1차 노출 차단(UX)이다.
                if AppConfig.freediveEnabled {
                    gasChipButton(
                        label: "dive_mode.freedive".localized,
                        icon: "lungs.fill",
                        isSelected: vm.settings.diveMode == .freedive
                    ) {
                        vm.settings.diveMode = .freedive
                        vm.saveSettings()
                    }
                }
            }
            if scubaBlocked {
                Text("dive_mode.scuba_unavailable_watch".localized)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, DiveSpacing.xs)
            }
            if vm.settings.diveMode == .freedive {
                Text("dive_mode.freedive_note".localized)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                    .padding(.horizontal, DiveSpacing.xs)
            }
        }
    }

    // v1.2: 프리다이빙 종목 (수심 / 정적 STA / 다이나믹 DYN)
    private var freediveDisciplineSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            HStack(spacing: DiveSpacing.sm) {
                disciplineChip(.depth, icon: "arrow.down.to.line")
                disciplineChip(.staticApnea, icon: "timer")
            }
            // v2.0: 다이나믹 2종(DYN/DNF) — 수동 타이머 + 랩 거리(풀길이×랩)
            HStack(spacing: DiveSpacing.sm) {
                disciplineChip(.dynamicApnea, icon: "arrow.left.and.right")
                disciplineChip(.dynamicNoFins, icon: "figure.pool.swim")
            }
        }
    }

    private func disciplineChip(_ d: FreediveDiscipline, icon: String) -> some View {
        let isSelected = vm.settings.freediveDiscipline == d
        return Button {
            vm.settings.freediveDiscipline = d
            vm.saveSettings()
        } label: {
            VStack(spacing: DiveSpacing.xs) {
                Image(systemName: icon).font(DiveTypography.Phone.body)
                Text(d.localizedName)
                    .font(DiveTypography.Phone.label)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, DiveSpacing.md)
            .foregroundColor(isSelected ? .white : DiveColors.iphoneLabelSecondary)
            .background(isSelected ? DiveColors.depthAdaptive : DiveColors.iphoneCard)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous)
                    .stroke(isSelected ? Color.clear : DiveColors.iphoneCardBorder, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])   // v2.1 (전체 점검): 채움색만으로는 VoiceOver가 선택을 모른다
    }

    // MARK: - Freedive 목표·알람 설정 (v1.2)

    /// FreediveSettings 필드 바인딩 — set 시 즉시 영속화.
    private func fsBinding<T>(_ keyPath: WritableKeyPath<FreediveSettings, T>) -> Binding<T> {
        Binding(
            get: { vm.settings.freediveSettings[keyPath: keyPath] },
            set: { vm.settings.freediveSettings[keyPath: keyPath] = $0; vm.saveSettings() }
        )
    }

    private func fsTimeLabel(_ s: Int) -> String { String(format: "%d:%02d", s / 60, s % 60) }

    @ViewBuilder
    private var freediveSettingsSection: some View {
        let s = vm.settings.freediveSettings
        let disc = vm.settings.freediveDiscipline
        VStack(spacing: DiveSpacing.sm) {
            switch disc {
            case .depth:
                // v2.0: 수심 종목 스타일 태그(CWT/CWTB/FIM) — 감지 흐름 동일, 기록·표시 구분용.
                //   (P2 수정) 세그먼트는 약어, 선택된 스타일의 전체 설명을 캡션으로 병기 + VoiceOver 라벨 명시.
                VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                    HStack {
                        Text("freedive.set.depth_style".localized)
                            .font(DiveTypography.Phone.body).foregroundColor(DiveColors.iphoneLabelPrimary)
                        Spacer()
                        Picker("freedive.set.depth_style".localized, selection: fsBinding(\.depthStyle)) {
                            ForEach(FreediveDepthStyle.allCases, id: \.self) { st in
                                Text(st.rawValue)
                                    .accessibilityLabel(Text(st.localizedName))
                                    .tag(st)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 190)
                        .accessibilityLabel(Text("freedive.set.depth_style".localized))
                    }
                    // 초보 사용자용 전체 설명 — 준비된 번역(localizedName) 사용
                    Text(s.depthStyle.localizedName)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                }
                // v1.1.7 (2026-09, 출시 감사): 저장은 미터인데 표시는 피트다. 스텝이 1 m면 피트
                //   사용자는 16/20/23/26 ft처럼만 도달해 50 ft·100 ft 같은 값을 설정할 수 없다.
                //   스쿠버 목표 수심에 이미 적용한 수정(같은 파일 L562)을 프리다이브에도 미러한다.
                Stepper(value: fsBinding(\.targetDepth), in: 5...100,
                        step: vm.settings.depthUnit == .feet ? UnitConversion.feetToMeters : 1.0) {
                    fsRowLabel("freedive.set.target_depth".localized,
                               UnitConversion.formatDepth(s.targetDepth, unit: vm.settings.depthUnit))
                }
                Stepper(value: fsBinding(\.maxDiveTime), in: 30...600, step: 10) {
                    fsRowLabel("freedive.set.max_time".localized, fsTimeLabel(s.maxDiveTime))
                }
            case .staticApnea:
                Stepper(value: fsBinding(\.staTargetTime), in: 30...900, step: 10) {
                    fsRowLabel("freedive.set.sta_target".localized, fsTimeLabel(s.staTargetTime))
                }
            case .dynamicApnea, .dynamicNoFins:
                // v2.0: 풀 길이 — 거리 = 풀길이 × 랩(워치에서 잠수 후 랩 입력)
                // v2.0 (UX): 야드 풀 지원 — 단위 기호(m/yd)는 만국 공통이라 세그먼트에 로컬라이즈 불필요.
                //   저장 길이 값은 선택 단위 그대로(25 = 25m 또는 25yd), 기록 거리는 항상 m 환산(워치 호출부).
                HStack {
                    Stepper(value: fsBinding(\.dynPoolLength), in: 10...100, step: 5) {
                        fsRowLabel("freedive.set.pool_length".localized,
                                   "\(s.dynPoolLength) \(s.dynPoolLengthIsYards ? "yd" : "m")")
                    }
                }
                Picker("freedive.set.pool_length".localized, selection: fsBinding(\.dynPoolLengthIsYards)) {
                    Text(verbatim: "m").tag(false)
                    Text(verbatim: "yd").tag(true)
                }
                .pickerStyle(.segmented)
                .accessibilityLabel(Text("freedive.set.pool_length".localized))
                Stepper(value: fsBinding(\.dynTargetDistance), in: 10...300, step: 5) {
                    // v1.1.7: 단위는 풀 단위를 따른다 — 야드 풀에서 목표만 미터로 적히던 불일치 수정.
                    fsRowLabel("freedive.set.dyn_target".localized,
                               "\(s.dynTargetDistance) \(s.dynPoolLengthIsYards ? "yd" : "m")")
                }
                // DYN/DNF 거리는 자동 측정이 불가 → 잠수 후 랩 입력(풀길이×랩)으로 기록됨을 명시
                Text("freedive.set.dyn_note".localized)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            // v1.1.7 (2026-09, 출시 감사): 수면휴식 하한·배수는 종목 무관 설정인데 `case .depth`
            //   안에 갇혀 있었다. 두 값은 FreediveStateEngine의 **수동 타이머 경로**(STA/DYN/DNF)에서도
            //   권장 휴식(`max(직전 잠수시간 × 배수, 하한)`)을 계산하고, 그 값이 휴식 부족 경고의
            //   기준이 된다 — STA/DYN 다이버는 자기가 받는 경고의 근거를 보지도 바꾸지도 못했다.
            //   maxDiveTime은 depth 경로(tickDiving)에서만 쓰이므로 위에 그대로 둔다.
            Stepper(value: fsBinding(\.minSurfaceInterval), in: 30...600, step: 10) {
                fsRowLabel("freedive.set.si_min".localized, fsTimeLabel(s.minSurfaceInterval))
            }
            Stepper(value: fsBinding(\.surfaceIntervalMultiplier), in: 1.0...5.0, step: 0.5) {
                fsRowLabel("freedive.set.si_multiplier".localized,
                           "×\(UnitConversion.decimal(s.surfaceIntervalMultiplier, fractionDigits: 1))")
            }
            Text("freedive.set.si_multiplier_note".localized)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            Divider().overlay(DiveColors.iphoneDivider)

            // 목표 도달 알림 — 수심(목표 수심)·STA(목표 시간)만 발화. DYN/DNF(거리)는 측정 불가 → 토글 숨김.
            if !disc.isDynamicFamily {
                Toggle(isOn: fsBinding(\.enableTargetAlarm)) {
                    Text("freedive.set.alarm_target".localized).font(DiveTypography.Phone.body)
                }
            }
            // 블랙아웃(SWB) 주의는 수심 경로(tickDiving)에서만 판정한다 — 종목 게이트 유지.
            if disc == .depth {
                Toggle(isOn: fsBinding(\.enableBlackoutWarning)) {
                    Text("freedive.set.alarm_blackout".localized).font(DiveTypography.Phone.body)
                }
            }
            // 휴식 부족 경고는 beginDive에서 발화한다 — 수동 타이머 종목도 같은 경로를 지난다.
            Toggle(isOn: fsBinding(\.enableSurfaceIntervalWarning)) {
                Text("freedive.set.alarm_si".localized).font(DiveTypography.Phone.body)
            }
        }
    }

    private func fsRowLabel(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(DiveTypography.Phone.body).foregroundColor(DiveColors.iphoneLabelPrimary)
            Spacer()
            Text(value).font(DiveTypography.Phone.body).monospacedDigit()
                .foregroundColor(DiveColors.depthAdaptive)
        }
    }

    private var waterTypeSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            HStack(spacing: DiveSpacing.sm) {
                gasChipButton(
                    label: "water_type.saltwater".localized,
                    icon: "water.waves",
                    isSelected: vm.settings.waterType == .saltwater
                ) {
                    vm.settings.waterType = .saltwater
                    vm.saveSettings()
                }

                gasChipButton(
                    label: "water_type.freshwater".localized,
                    icon: "drop.fill",
                    isSelected: vm.settings.waterType == .freshwater
                ) {
                    vm.settings.waterType = .freshwater
                    vm.saveSettings()
                }
            }

            Text("water_type.description".localized)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
                .padding(.horizontal, DiveSpacing.xs)
        }
    }

    // MARK: - Helpers

    private func gasChipButton(label: String, icon: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: DiveSpacing.sm) {
                Image(systemName: icon)
                    .font(.body)
                Text(label)
                    .font(DiveTypography.Phone.body)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, DiveSpacing.lg)
            .foregroundColor(isSelected ? .white : DiveColors.iphoneLabelSecondary)
            .background(isSelected ? DiveColors.depthAdaptive : DiveColors.iphoneCard)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                    .stroke(isSelected ? DiveColors.depthAdaptive : DiveColors.iphoneCardBorder, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        // v2.1 (2026-09-22, 전체 점검): 선택은 채움색으로만 표시돼 VoiceOver가 'Air, 버튼'과 'Nitrox, 버튼'을
        //   선택 여부와 무관하게 똑같이 읽었다 — 다이브에 쓸 가스·수질·모드를 확인할 수 없었다.
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func ppo2ChipButton(label: String, isSelected: Bool, isDangerous: Bool = false, action: @escaping () -> Void) -> some View {
        // v3.3: 위험 값은 주황색 표시
        let selectedColor: Color = isDangerous ? DiveColors.ndlWarning : DiveColors.depthAdaptive
        let borderColor: Color = isDangerous && !isSelected ? DiveColors.ndlWarning.opacity(0.4) : DiveColors.iphoneCardBorder
        // 선택 시: 위험(앰버 채움)은 흰 글자 대비 미달 → 어두운 글자, 일반(딥 틸)은 흰 글자.
        let labelColor: Color = isSelected
            ? (isDangerous ? DiveColors.background : .white)
            : (isDangerous ? DiveColors.ndlWarning : DiveColors.iphoneLabelSecondary)

        return Button(action: action) {
            Text(label)
                .font(DiveTypography.Phone.unitLarge)
                .frame(maxWidth: .infinity)
                .padding(.vertical, DiveSpacing.md)
                .foregroundColor(labelColor)
                .background(isSelected ? selectedColor : DiveColors.iphoneCard)
                .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                        .stroke(isSelected ? selectedColor : borderColor, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])   // v2.1 (전체 점검): 산소 독성 한계 선택 상태를 VoiceOver에 전달
    }

    private func alarmStepper<V: Strideable>(
        icon: String,
        label: String,
        color: Color,
        value: Binding<V>,
        range: ClosedRange<V>,
        step: V.Stride,
        format: @escaping (V) -> String
    ) -> some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            HStack(spacing: DiveSpacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                        .fill(color.opacity(0.15))
                        .frame(width: 44, height: 44)
                    Image(systemName: icon)
                        .font(.subheadline)
                        .foregroundColor(color)
                }
                Text(label)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
            }

            Stepper(value: value, in: range, step: step) {
                Text(format(value.wrappedValue))
                    .font(DiveTypography.Phone.unitLarge)
                    .foregroundColor(color)
            }
            .onChange(of: value.wrappedValue) { vm.saveSettings() }
        }
        .glassCard()
    }

    private func calculateMOD() -> Double {
        let fo2 = Double(vm.tankConfig.oxygenPercent) / 100.0
        guard fo2 > 0 else { return 0 }
        return GasPhysics.maxOperatingDepth(fO2: fo2, ppO2Max: vm.settings.ppO2Dive)
    }
}

// MARK: - Alarm Settings

// MARK: - General Settings

struct GeneralSettingsView: View {
    @ObservedObject var vm: iPhoneDiveViewModel
    @State private var showSavedToast: Bool = false
    // v3.4 R8: Reset Defaults 확인 alert 상태
    @State private var showResetDefaultsAlert: Bool = false

    var body: some View {
        // P1: 네이티브 grouped List. 세그먼티드 피커/토글은 행으로, NavigationLink는 네이티브 행으로.
        List {
            Section {
                Picker("", selection: $vm.settings.depthUnit) {
                    ForEach(DepthUnit.allCases, id: \.self) { unit in
                        Text(unit.localizedName).tag(unit)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .onChange(of: vm.settings.depthUnit) {
                    vm.saveSettings()
                    triggerSavedToast($showSavedToast)
                }
                .diveListRow()
            } header: {
                listSectionHeader("general.depth".localized)
            }

            Section {
                Picker("", selection: $vm.settings.temperatureUnit) {
                    ForEach(TemperatureUnit.allCases, id: \.self) { unit in
                        Text(unit.rawValue).tag(unit)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .onChange(of: vm.settings.temperatureUnit) {
                    vm.saveSettings()
                    triggerSavedToast($showSavedToast)
                }
                .diveListRow()
            } header: {
                listSectionHeader("general.temperature".localized)
            }

            // v5 r (2026-05-29): 압력(bar/psi)·용량(L/cuft) 단위 피커는 현재 화면 어디에도 적용되지 않아
            //   (앱 전체가 bar/L 표시) 잘못된 기대를 줄 수 있어 v1에서 숨김. 변환 적용은 차기 버전 예정.
            //   설정값 자체는 보존되므로 추후 표시에 연결만 하면 됨. depth(m/ft)·temp(°C/°F)는 정상 동작.

            Section {
                toggleRow(label: "general.enable_live_activity".localized, desc: "general.live_activity_desc".localized, isOn: $vm.settings.enableLiveActivity)
                    .diveListRow()
                    .onChange(of: vm.settings.enableLiveActivity) { _, on in
                        // v1.1.2 (2026-06) liveactivity-toggle-safety: 이 토글은 'Dynamic Island/잠금화면 위젯'만
                        //   켜고 끈다. OFF여도 인앱 No-Fly 안전 카드 + 비행금지 해제 백업 로컬 알림은 전체 기간 유지해야
                        //   한다(안전 리마인더). 따라서 endActivity()(카드/알림/영속 데이터까지 전부 정리)가 아니라
                        //   ActivityKit 활동만 끝내는 endLiveActivityOnly()를 호출한다.
                        //   기간 중 다시 ON이면 살아있는 noFlyEndDate 기준으로 위젯만 재시작.
                        if on {
                            NoFlyLiveActivityManager.shared.restartLiveActivityIfNeeded()
                        } else {
                            NoFlyLiveActivityManager.shared.endLiveActivityOnly()
                        }
                    }
                // v1.2 (2026-06 실사용 점검): HealthKit OFF 시 .underwaterDiving 워크아웃이 시작되지 않아
                //   HK underwaterDepth 샘플이 생성되지 않음 → CM(shallow-depth 엔타이틀먼트)만 남아 ~6m 한정.
                //   '심박만 꺼진다'는 오해를 막기 위해 6m 초과 수심 측정 불가를 토글 설명으로 명시 고지.
                // v2.1 (2026-09-22, 단위 점검): 한계 수심(6 m = CoreMotion 얕은 수심 엔타이틀먼트)도 사용자 단위로 — 이 문구는
                //   단위 선택란 **바로 아래**에 있어, 피트를 고른 직후에도 "6 m"가 남아 보였다. 워치의 같은 안내와 같은 방식(%@).
                toggleRow(label: "general.enable_healthkit".localized,
                          desc: String(format: "general.healthkit_desc".localized,
                                       UnitConversion.formatDepth(6.0, unit: vm.settings.depthUnit, fractionDigits: 0)),
                          isOn: $vm.settings.enableHealthKit)
                    .diveListRow()
            }

            Section {
                // P1 fix: 카드를 라벨로 두고 NavigationLink는 투명 배경에 숨겨
                //         네이티브 disclosure accessory(이중 셰브런/카드 폭 축소)를 제거.
                settingsNavigationRow(
                    icon: "icloud.fill",
                    label: "cloud.nav_label".localized,
                    subtitle: "cloud.nav_subtitle".localized,
                    color: DiveColors.statBlue
                )
                .background(
                    NavigationLink {
                        CloudBackupSettingsView(vm: vm)
                    } label: { EmptyView() }
                    .opacity(0)
                )
                .diveListRow()
            }

            // v3.4 R8: Reset Defaults도 Watch와 동일하게 확인 alert 추가 (오탭 방지)
            Section {
                Button {
                    showResetDefaultsAlert = true
                } label: {
                    Text("general.reset_defaults".localized)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, DiveSpacing.lg)
                        .background(DiveColors.iphoneCard)
                        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
                        .overlay(RoundedRectangle(cornerRadius: DiveColors.cardRadius).stroke(DiveColors.iphoneCardBorder, lineWidth: 1))
                }
                .diveListRow()
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .navigationTitle(Text("settings.general".localized))
        .navigationBarTitleDisplayMode(.inline)
        .settingsSavedToast(isShowing: $showSavedToast)
        .alert("alert.reset_defaults.title".localized, isPresented: $showResetDefaultsAlert) {
            Button("common.cancel".localized, role: .cancel) { }
            Button("common.reset".localized, role: .destructive) {
                vm.settings = AppSettings()
                vm.saveSettings()
            }
        } message: {
            Text("alert.reset_defaults.body".localized)
        }
    }

    private func toggleRow(label: String, desc: String?, isOn: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: DiveSpacing.xs) {
            Toggle(isOn: isOn) {
                VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                    Text(label)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                    if let desc = desc {
                        Text(desc)
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                    }
                }
            }
            .tint(DiveColors.depthAdaptive)
            .onChange(of: isOn.wrappedValue) { vm.saveSettings() }
        }
        .glassCard()
    }

    private func settingsNavigationRow(icon: String, label: String, subtitle: String, color: Color) -> some View {
        HStack(spacing: DiveSpacing.lg) {
            ZStack {
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                    .fill(color.opacity(0.12))
                    .frame(width: 44, height: 44)
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundColor(color)
            }

            VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                Text(label)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                Text(subtitle)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
        }
        .glassCard()
    }
}

private enum RestoreAlertKind: Identifiable {
    case merge
    case replace

    var id: String {
        switch self {
        case .merge: return "merge"
        case .replace: return "replace"
        }
    }

    var strategy: CloudRestoreStrategy {
        switch self {
        case .merge: return .merge
        case .replace: return .replace
        }
    }
}

struct CloudBackupSettingsView: View {
    @ObservedObject var vm: iPhoneDiveViewModel
    @ObservedObject private var cloud = CloudKitManager.shared
    @EnvironmentObject private var authManager: AuthManager

    @State private var isWorking = false
    @State private var statusMessage: String?
    @State private var activeRestoreAlert: RestoreAlertKind?

    var body: some View {
        // P1: 네이티브 grouped List. 상태 카드/컨트롤/복원/개인정보를 섹션별로 배치.
        List {
            Section {
                backupStatusCard.diveListRow()
            }
            Section {
                backupControls.diveListRow()
            } header: {
                listSectionHeader("cloud.section_controls".localized)
            }
            Section {
                restoreSection.diveListRow()
            } header: {
                listSectionHeader("cloud.section_restore".localized)
            }
            Section {
                privacySection.diveListRow()
            } header: {
                listSectionHeader("cloud.section_privacy".localized)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .navigationTitle("cloud.nav_title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await cloud.refreshAccountStatus()
        }
        .alert(item: $activeRestoreAlert) { alert in
            let strategy = alert.strategy
            let title = strategy == .merge ? "cloud.alert_merge_title".localized : "cloud.alert_replace_title".localized
            let message = strategy == .merge ? "cloud.alert_merge_msg".localized : "cloud.alert_replace_msg".localized
            let action = strategy == .merge ? "cloud.alert_merge".localized : "cloud.alert_replace".localized

            return Alert(
                title: Text(title),
                message: Text(message),
                primaryButton: .destructive(Text(action)) {
                    Task { await restore(strategy: strategy) }
                },
                secondaryButton: .cancel(Text("cloud.alert_cancel".localized))
            )
        }
    }

    private var backupStatusCard: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            HStack(spacing: DiveSpacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                        .fill(statusColor.opacity(0.15))
                        .frame(width: 44, height: 44)
                    Image(systemName: cloud.isICloudAvailable ? "checkmark.icloud.fill" : "icloud.slash.fill")
                        .font(.title2)
                        .foregroundColor(statusColor)
                }

                VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                    Text("cloud.status_title".localized)
                        .font(DiveTypography.Phone.cardTitle)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                    Text(statusText)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                }
                Spacer()
            }

            Divider()
                .overlay(DiveColors.iphoneCardBorder)

            // v2.1 (2026-09-22, 전체 점검): 이름이 없을 때의 대체값을 번역한다. displayName은 로그아웃 후 다시
            //   로그인하면(Apple이 fullName을 한 번만 보낸다) 또는 이름을 숨긴 사용자에게 nil이라, 13개 로케일에서
            //   '로그인: Apple Account'처럼 영어가 섞였다.
            statusLine(label: "cloud.label_signed_in".localized, value: authManager.signedInAccountLabel)   // v2.1 전체 점검: 대체값은 AuthManager 한 곳
            statusLine(label: "cloud.label_backup".localized, value: cloud.backupEnabled ? "cloud.value_enabled".localized : "cloud.value_off".localized)
            statusLine(label: "cloud.label_last_backup".localized, value: lastBackupText)
            statusLine(label: "cloud.label_local_logs".localized, value: "\(vm.logs.count)")

            if let statusMessage {
                Text(statusMessage)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.statCyan)
                    .padding(.top, DiveSpacing.xs)
            }
        }
        .glassCard()
    }

    private var backupControls: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            Toggle(isOn: Binding(
                get: { cloud.backupEnabled },
                set: { newValue in
                    cloud.setBackupEnabled(newValue)
                    statusMessage = newValue ? "cloud.msg_enabled".localized : "cloud.msg_disabled".localized
                    if newValue {
                        Task { await prepareIfNeeded() }
                    }
                }
            )) {
                VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                    Text("cloud.toggle_use".localized)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                    Text("cloud.toggle_desc".localized)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                }
            }
            .tint(DiveColors.depthAdaptive)
            .glassCard()

            Button {
                Task { await runBackupNow() }
            } label: {
                actionRow(
                    icon: "arrow.clockwise.icloud.fill",
                    label: isWorking ? "cloud.btn_syncing".localized : "cloud.btn_backup_now".localized,
                    subtitle: "cloud.btn_backup_desc".localized,
                    color: DiveColors.statBlue
                )
            }
            .buttonStyle(.plain)
            .disabled(!cloud.backupEnabled || !cloud.isICloudAvailable || isWorking)
        }
    }

    private var restoreSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            Button {
                activeRestoreAlert = .merge
            } label: {
                actionRow(
                    icon: "square.stack.3d.up.fill",
                    label: "cloud.btn_restore_merge".localized,
                    subtitle: "cloud.btn_restore_merge_desc".localized,
                    color: DiveColors.statCyan
                )
            }
            .buttonStyle(.plain)
            .disabled(!cloud.backupEnabled || !cloud.isICloudAvailable || isWorking)

            Button {
                activeRestoreAlert = .replace
            } label: {
                actionRow(
                    icon: "arrow.triangle.2.circlepath.icloud.fill",
                    label: "cloud.btn_restore_replace".localized,
                    subtitle: "cloud.btn_restore_replace_desc".localized,
                    color: DiveColors.statAmber
                )
            }
            .buttonStyle(.plain)
            .disabled(!cloud.backupEnabled || !cloud.isICloudAvailable || isWorking)
        }
    }

    private var privacySection: some View {
        // 카드-속-카드 제거: 단일 각주는 섹션 본문 그대로(레이블 secondary로 대비 확보).
        Text("cloud.privacy_desc".localized)
            .font(DiveTypography.Phone.caption)
            .foregroundColor(DiveColors.iphoneLabelSecondary)
            .lineSpacing(2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var statusColor: Color {
        if !cloud.backupEnabled { return DiveColors.iphoneLabelTertiary }
        return cloud.isICloudAvailable ? DiveColors.statEmerald : DiveColors.statAmber
    }

    private var statusText: String {
        if !cloud.backupEnabled {
            return "cloud.status_off".localized
        }
        return cloud.isICloudAvailable
            ? "cloud.status_on".localized
            : "cloud.status_unavailable".localized
    }

    private var lastBackupText: String {
        guard let lastSync = cloud.lastSyncDate else { return "cloud.value_never".localized }
        return lastSync.formatted(date: .abbreviated, time: .shortened)
    }

    private func statusLine(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
            Spacer()
            Text(value)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelPrimary)
                .multilineTextAlignment(.trailing)
        }
    }

    private func actionRow(icon: String, label: String, subtitle: String, color: Color) -> some View {
        HStack(spacing: DiveSpacing.lg) {
            ZStack {
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                    .fill(color.opacity(0.12))
                    .frame(width: 44, height: 44)
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundColor(color)
            }

            VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                Text(label)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                Text(subtitle)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()
        }
        .glassCard()
    }

    private func prepareIfNeeded() async {
        await cloud.refreshAccountStatus()
        guard cloud.backupEnabled, cloud.isICloudAvailable else { return }
        await vm.prepareCloudSync()
        statusMessage = "cloud.msg_initial_sync".localized
    }

    private func runBackupNow() async {
        isWorking = true
        DiagnosticLog.log("backupNow tapped (local logs=\(vm.logs.count))", "backup")
        await cloud.refreshAccountStatus()
        guard cloud.backupEnabled, cloud.isICloudAvailable else {
            statusMessage = "cloud.msg_unavailable".localized
            DiagnosticLog.log("backupNow aborted — iCloud unavailable (enabled=\(cloud.backupEnabled))", "backup")
            isWorking = false
            return
        }
        // v4.0.8 (audit fix): 실패 여부 정확히 안내. 기존엔 silent fail 해도 "백업 완료" 표시.
        let success = await vm.runManualCloudBackup()
        if success {
            cloud.noteSuccessfulSync()
            statusMessage = String(format: "cloud.msg_backup_done".localized, lastBackupText)
            DiagnosticLog.log("backupNow OK", "backup")
        } else {
            // v1.1.2 (2026-06): .failed/.offline 모두 친화 사유 표시(일시 실패도 차분히). 원시 CKError 노출 안 함.
            statusMessage = vm.cloudSyncReason ?? "cloud.msg_backup_failed".localized
            DiagnosticLog.log("backupNow FAILED reason=\(vm.cloudSyncReason ?? "nil→generic")", "backup")
        }
        isWorking = false
    }

    private func restore(strategy: CloudRestoreStrategy) async {
        isWorking = true
        await cloud.refreshAccountStatus()
        guard cloud.backupEnabled, cloud.isICloudAvailable else {
            statusMessage = "cloud.msg_restore_unavailable".localized
            isWorking = false
            return
        }
        // v1.2 (audit fix P2): fetch 실패(restoreDiveLogs nil → false) 시 로컬을 보존하고 그대로 종료하는데
        //   기존엔 무조건 noteSuccessfulSync() + "복원 완료" 표시 → 동기화 타임스탬프까지 갱신되어 실패가 성공으로 둔갑.
        DiagnosticLog.log("restore tapped strategy=\(strategy == .merge ? "merge" : "replace") (local logs=\(vm.logs.count))", "restore")
        let success = await vm.restoreDiveLogsFromCloud(strategy: strategy)
        if success {
            cloud.noteSuccessfulSync()
            statusMessage = strategy == .merge
                ? "cloud.msg_merge_done".localized
                : "cloud.msg_replace_done".localized
            DiagnosticLog.log("restore OK strategy=\(strategy == .merge ? "merge" : "replace") → local logs=\(vm.logs.count)", "restore")
        } else {
            // v1.1.2 (2026-06): .failed/.offline 모두 친화 사유 표시(원시 CKError 노출 안 함).
            statusMessage = vm.cloudSyncReason ?? "cloud.msg_restore_failed".localized
            DiagnosticLog.log("restore FAILED/refused reason=\(vm.cloudSyncReason ?? "nil") (local preserved)", "restore")
        }
        isWorking = false
    }
}

// MARK: - Watch Settings

struct WatchSettingsView: View {
    @ObservedObject var vm: iPhoneDiveViewModel
    /// 2.2.2 (160): 워치 앱이 보고한 버전을 연결 카드 아래 한 줄로 보인다(PairedWatchAppVersion.swift) — 저빈도 published.
    @ObservedObject private var connectivity = WatchConnectivityManager.shared
    /// v2.0 (감사): 두 동기화 버튼이 성공·실패 어느 쪽도 알려주지 않았다. 전송 요청 자체는
    ///   비동기라 결과를 즉시 알 수 없지만, 최소한 (a) 눌렸다는 사실과 (b) 워치 미연결로
    ///   아무 일도 일어나지 않는 상태는 화면에 나와야 한다 — 이 버튼은 로그 복구 경로다.
    @State private var showSyncRequestedToast = false

    var body: some View {
        // P1: 네이티브 grouped List. 연결 상태 카드/동기화/설정 가이드/디스플레이 섹션.
        List {
            Section {
                HStack(spacing: DiveSpacing.lg) {
                    ZStack {
                        RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                            .fill(vm.isWatchConnected ? DiveColors.statEmerald.opacity(0.15) : DiveColors.iphoneElevated)  // v3.5
                            .frame(width: 44, height: 44)
                        Image(systemName: "applewatch")
                            .font(.title2)
                            .foregroundColor(vm.isWatchConnected ? DiveColors.statEmerald : DiveColors.iphoneLabelSecondary)
                    }

                    VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                        Text("general.connection_status".localized)
                            .font(DiveTypography.Phone.body)
                            .foregroundColor(DiveColors.iphoneLabelPrimary)
                        HStack(spacing: DiveSpacing.sm) {
                            Circle()
                                .fill(vm.isWatchConnected ? DiveColors.statEmerald : DiveColors.iphoneLabelTertiary)
                                .frame(width: 8, height: 8)
                            Text(vm.isWatchConnected ? "general.connected".localized : "general.disconnected".localized)
                                .font(DiveTypography.Phone.caption)
                                .foregroundColor(vm.isWatchConnected ? DiveColors.statEmerald : DiveColors.iphoneLabelSecondary)
                        }
                        // 2.2.2 (160): 워치 앱 버전 — 보고된 버전 또는 '보고 없음(옛 버전)'. 모르면 줄을 그리지 않는다.
                        if let appVersion = PairedWatchAppVersion.displayValue(connectivity.pairedWatchAppVersion,
                                                                               olderFormat: "watch.app_version.older_fmt".localized) {
                            Text("watch.app_version.label".localized + ": " + appVersion)
                                .font(DiveTypography.Phone.caption)
                                .foregroundColor(DiveColors.iphoneLabelSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer()
                }
                .glassCard()
                .diveListRow()
            }

            Section {
                VStack(alignment: .leading, spacing: DiveSpacing.md) {
                    VStack(spacing: DiveSpacing.sm) {
                        syncButton(icon: "arrow.right.circle.fill", label: "general.sync_to_watch".localized) {
                            // v1.1.4 (델타 감사 MED): 수동 버튼 = 명시적 전체 재푸시 의도 → 설정+탱크 모두.
                            vm.syncAllToWatch()
                            withAnimation { showSyncRequestedToast = true }
                        }
                        .disabled(!vm.isWatchConnected)
                        syncButton(icon: "arrow.triangle.2.circlepath", label: "general.sync_all".localized) {
                            // v1.2 (2026-06 실사용 점검): iPhone 교체/재설치 복구 — Watch에
                            // synced 마킹 무시 전체 재전송 요청 (이전엔 watch 측 no-op 스텁)
                            vm.syncWithWatch(fullLogResend: true)
                            withAnimation { showSyncRequestedToast = true }
                        }
                        .disabled(!vm.isWatchConnected)
                    }

                    Text("general.sync_desc".localized)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                        .padding(.leading, DiveSpacing.xs)
                }
                .diveListRow()
            } header: {
                listSectionHeader("general.sync_options".localized)
            }

            // MARK: - Setup Guide
            Section {
                // P1 fix: 카드를 라벨로, NavigationLink는 숨긴 배경에 둬 네이티브 셰브런 제거.
                HStack(spacing: DiveSpacing.lg) {
                    ZStack {
                        RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                            .fill(DiveColors.statCyan.opacity(0.15))
                            .frame(width: 44, height: 44)
                        Image(systemName: "applewatch.side.right")
                            .font(.title2)
                            .foregroundColor(DiveColors.statCyan)
                    }

                    VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                        Text("settings.watch_setup_title".localized)
                            .font(DiveTypography.Phone.body)
                            .foregroundColor(DiveColors.iphoneLabelPrimary)
                        Text("settings.watch_setup_desc".localized)
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                }
                .padding(DiveSpacing.lg)
                .background(DiveColors.iphoneCard)
                .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
                .overlay(RoundedRectangle(cornerRadius: DiveColors.cardRadius).stroke(DiveColors.iphoneCardBorder, lineWidth: 1))
                .background(
                    NavigationLink(destination: WatchSetupGuideView(pushedUnderTabBar: true)) { EmptyView() }
                        .opacity(0)
                )
                .pressAnimation()
                .diveListRow()
            } header: {
                listSectionHeader("settings.watch_setup_section".localized)
            }

            // MARK: - Dive Display Customization
            Section {
                // P1 fix: 카드를 라벨로, NavigationLink는 숨긴 배경에 둬 네이티브 셰브런 제거.
                HStack(spacing: DiveSpacing.lg) {
                    ZStack {
                        RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                            .fill(DiveColors.statCyan.opacity(0.15))
                            .frame(width: 44, height: 44)
                        Image(systemName: "square.grid.2x2")
                            .font(.title2)
                            .foregroundColor(DiveColors.statCyan)
                    }

                    VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                        Text("settings.dive_display".localized)
                            .font(DiveTypography.Phone.body)
                            .foregroundColor(DiveColors.iphoneLabelPrimary)
                        Text("settings.dive_display_desc".localized)
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                }
                .padding(DiveSpacing.lg)
                .background(DiveColors.iphoneCard)
                .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
                .overlay(RoundedRectangle(cornerRadius: DiveColors.cardRadius).stroke(DiveColors.iphoneCardBorder, lineWidth: 1))
                .background(
                    NavigationLink(destination: WatchDisplayConfigView(vm: vm)) { EmptyView() }
                        .opacity(0)
                )
                .pressAnimation()
                .diveListRow()
            } header: {
                listSectionHeader("settings.display_section".localized)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .navigationTitle(Text("settings.watch".localized))
        .navigationBarTitleDisplayMode(.inline)
        .settingsSavedToast(isShowing: $showSyncRequestedToast, messageKey: "settings.sync_requested")
        .onChange(of: showSyncRequestedToast) { _, shown in
            guard shown else { return }
            Task {
                try? await Task.sleep(nanoseconds: 1_800_000_000)
                withAnimation { showSyncRequestedToast = false }
            }
        }
    }

    private func syncButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: DiveSpacing.md) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundColor(vm.isWatchConnected ? DiveColors.depthAdaptive : DiveColors.iphoneLabelTertiary)
                Text(label)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(vm.isWatchConnected ? DiveColors.iphoneLabelPrimary : DiveColors.iphoneLabelSecondary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
            }
            .padding(DiveSpacing.lg)
            .background(DiveColors.iphoneCard)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
            .overlay(RoundedRectangle(cornerRadius: DiveColors.cardRadius).stroke(DiveColors.iphoneCardBorder, lineWidth: 1))
        }
        .pressAnimation()
        .disabled(!vm.isWatchConnected)
    }
}

// MARK: - 저장 버튼 결과 (2.2 §17-2 리뷰)

/// 프로필·안전 화면 '저장' 버튼이 누른 뒤 보이는 결과. 종전에는 쓰지 않았을 때도(데이터 접근이 닫혀 있거나 응급번호가
///   거절됨) 언제나 '저장 완료!'를 띄웠다 — 사용자는 저장된 줄 알고 떠나고, 다음에 열면 값이 없다.
///   '저장됨'은 사용자가 바꾼 것이 **모두** 쓰였을 때만이다.
enum ProfileSaveFeedback: Equatable {
    /// 바꾼 것이 모두 쓰였다.
    case saved
    /// 일부 필드(응급번호 등)가 유효하지 않아 쓰이지 않았다 — 나머지 유효한 변경은 쓰였다. 어느 필드인지는 필드 아래 안내가 말한다.
    case partlySaved
    /// 데이터 접근이 닫혀 있어(로그아웃·계정 삭제·다른 소유자) 아무것도 쓰지 않았다.
    case notSaved

    static func after(dataAccessReady: Bool, rejected: Set<ProfileEditField>) -> ProfileSaveFeedback {
        guard dataAccessReady else { return .notSaved }
        return rejected.isEmpty ? .saved : .partlySaved
    }

    var labelKey: String {
        switch self {
        case .saved: return "settings.profile_saved"
        case .partlySaved: return "settings.profile_partly_saved"
        case .notSaved: return "settings.profile_not_saved"
        }
    }

    var symbolName: String {
        self == .saved ? "checkmark.circle.fill" : "exclamationmark.circle"
    }
}

// MARK: - Profile Settings (Figma: 프로필 — 다이버 정보 및 자격증)

struct ProfileSettingsView: View {
    @ObservedObject var vm: iPhoneDiveViewModel

    @State private var profile = UserProfile.load()
    /// 2.2 (§17-2): 화면을 열 때 디스크에 있던 값 — 떠날 때 '바꾼 필드'를 가르는 기준(ProfileEditCommit).
    @State private var baseline = UserProfile.load()
    @Environment(\.scenePhase) private var scenePhase
    /// 2.2 (§17-2 리뷰): 저장 버튼의 결과. '저장됨'은 바꾼 것이 모두 쓰였을 때만 뜬다(ProfileSaveFeedback).
    @State private var saveFeedback: ProfileSaveFeedback? = nil
    /// 완료 색(successProminent)은 바꾼 것이 모두 쓰였을 때만.
    private var showSaveConfirmation: Bool { saveFeedback == .saved }
    @State private var profileImage: UIImage? = nil
    @State private var showingImagePicker = false
    // v1.1.4 (2026-07): 화면 진입 시 onAppear가 디스크 사진을 로드하며 profileImage를 세팅하면
    //   .onChange(of: profileImage)가 발동해 백업이 도는(그리고 "백업 중" 오버레이가 뜨는) 문제.
    //   초기 로드로 인한 첫 onChange만 억제 → 백업은 저장/실제 사진변경 때만 동작.
    @State private var suppressInitialPhotoSync = false
    @State private var showingImageSource = false
    @FocusState private var focusedField: ProfileField?
    // v1.1.4 (2026-07 실기기 피드백): 구독자도 프로필에서 로그아웃할 수 있게(기존엔 페이월 X에서만 가능).
    @EnvironmentObject private var authManager: AuthManager
    @State private var showSignOutConfirmation = false

    private enum ProfileField: Hashable {
        case name, emergencyContact
    }

    var body: some View {
        // P1: 네이티브 grouped List. 아바타/저장 버튼/위험 영역은 풀폭 행으로 삽입.
        List {
            // Profile avatar with photo picker
            Section {
                VStack(spacing: DiveSpacing.md) {
                    Button {
                        showingImageSource = true
                    } label: {
                        ZStack {
                            if let image = profileImage {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 100, height: 100)
                                    .clipShape(Circle())
                                    .overlay(Circle().stroke(DiveColors.depthAdaptive.opacity(0.4), lineWidth: 2))
                            } else {
                                // v1.1.4 (2026-07 리뷰): off-palette 퍼플 → 브랜드 시안(ProfileTabView 아이덴티티 아바타와 일관).
                                Circle()
                                    .fill(DiveColors.statCyan.opacity(0.16))
                                    .frame(width: 100, height: 100)
                                Image(systemName: "person.fill")
                                    .font(.largeTitle)
                                    .foregroundColor(DiveColors.statCyan)
                            }

                            // 카메라 배지
                            VStack {
                                Spacer()
                                HStack {
                                    Spacer()
                                    ZStack {
                                        Circle()
                                            .fill(DiveColors.depthAdaptive)
                                            .frame(width: 30, height: 30)
                                        Image(systemName: "camera.fill")
                                            .font(DiveTypography.Phone.caption)
                                            .foregroundColor(.white)
                                    }
                                }
                            }
                            .frame(width: 100, height: 100)
                        }
                    }
                    .buttonStyle(.plain)
                    // v2.1 (2026-09-22, 전체 점검): 라벨이 이미지(사진 + 카메라 배지)뿐이라 VoiceOver가
                    //   '버튼'으로만 읽었다 — 여는 대화상자의 제목(프로필 사진)을 이름으로 준다.
                    .accessibilityLabel(Text("profile.photo_dialog_title".localized))

                    Text("settings.profile_edit_hint".localized)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                }
                .frame(maxWidth: .infinity)
                .diveListRow()
            }

            // Diver info
            Section {
                inputRow(label: "settings.profile_name".localized, text: $profile.diverName, placeholder: "settings.profile_name_placeholder".localized, field: .name)
                    .diveListRow()
            } header: {
                listSectionHeader("settings.profile_diver_info".localized)
            }

            // Certification
            Section {
                VStack(spacing: DiveSpacing.sm) {
                    pickerRow(label: "settings.profile_cert_level".localized) {
                        // v5 r (2026-05-29): 표시 라벨만 로컬라이즈, tag(저장값)는 영문 유지(CloudKit/UserDefaults 호환)
                        Picker("", selection: $profile.certLevel) {
                            // v1.1.5 (2026-07): 'None' 추가 — 무자격/비공개 사용자가 되돌릴 수 있게(tag "" = 미설정).
                            Text("cert.none".localized).tag("")
                            Text("cert.open_water".localized).tag("Open Water")
                            Text("cert.advanced".localized).tag("Advanced Open Water")
                            Text("cert.rescue".localized).tag("Rescue Diver")
                            Text("cert.divemaster".localized).tag("Divemaster")
                            Text("cert.instructor".localized).tag("Instructor")
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .tint(DiveColors.depthAdaptive)
                    }

                    pickerRow(label: "settings.profile_cert_agency".localized) {
                        Picker("", selection: $profile.certAgency) {
                            // v1.1.5 (2026-07): 'None' 추가 — 되돌리기 가능(tag "" = 미설정).
                            Text("cert.none".localized).tag("")
                            Text("PADI").tag("PADI")
                            Text("SSI").tag("SSI")
                            Text("NAUI").tag("NAUI")
                            Text("SDI/TDI").tag("SDI/TDI")
                            Text("CMAS").tag("CMAS")
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .tint(DiveColors.depthAdaptive)
                    }
                }
                .diveListRow()
            } header: {
                listSectionHeader("settings.profile_certification".localized)
            }

            // Emergency contact
            Section {
                inputRow(label: "settings.profile_emergency_contact".localized, text: $profile.emergencyContact, placeholder: "settings.profile_emergency_placeholder".localized, field: .emergencyContact)
                    .diveListRow()
            } header: {
                listSectionHeader("settings.profile_emergency".localized)
            }

            // Save button
            Section {
                Button(action: saveProfile) {
                    HStack(spacing: DiveSpacing.sm) {
                        Image(systemName: saveFeedback?.symbolName ?? "square.and.arrow.down")
                            .font(.body)
                        Text(saveFeedback?.labelKey.localized ?? "button.save".localized)
                            .font(DiveTypography.Phone.cardTitle)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, DiveSpacing.lg)
                    .background(showSaveConfirmation ? DiveColors.successProminent : DiveColors.accentProminent)   // v2.1: 다크에서 흰 글자 1.9:1이던 statEmerald 대신
                    .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
                }
                .pressAnimation()
                .animation(.easeInOut(duration: 0.3), value: saveFeedback)
                .diveListRow()
            }

            // v1.1.4 (2026-07 실기기 피드백): 로그아웃 (구독자 포함 — 계정 삭제와 별개의 가역 액션)
            Section {
                signOutSection.diveListRow()
            }

            // v4.0.5: Danger Zone — 계정 삭제 (Apple Guideline 5.1.1(v))
            // 프로필 정보와 함께 표시되는 자연스러운 위치
            Section {
                dangerZoneSection.diveListRow()
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .navigationTitle(Text("settings.profile".localized))
        .navigationBarTitleDisplayMode(.inline)
        // 로그아웃 확인 — RootView가 자동으로 SignInView로 전환
        .alert("paywall.exit_title".localized, isPresented: $showSignOutConfirmation) {
            Button("paywall.exit_confirm".localized, role: .destructive) { authManager.signOut() }
            Button("paywall.exit_cancel".localized, role: .cancel) { }
        } message: {
            Text("paywall.exit_message".localized)
        }
        .onAppear {
            // 다른 뷰(Safety 등)에서 저장한 최신 데이터 반영
            profile = UserProfile.load()
            baseline = profile
            // 프로필 사진 로드 — 이 로드로 인한 첫 onChange(백업 트리거)는 억제(진입만으로 백업 안 됨)
            if let data = UserProfile.loadProfilePhoto(), let img = UIImage(data: data) {
                suppressInitialPhotoSync = true
                profileImage = img
            }
        }
        // 2.2 (오너 결정 §17-2): Back(또는 탭 전환·하위 화면 진입)으로 떠날 때, 그리고 앱이 백그라운드로 갈 때 편집을 저장한다.
        //   종전에는 목록 맨 아래 '저장' 버튼만 썼다 — 이름·응급 연락처를 고치고 Back을 누르면 경고 없이 버려졌다.
        .onDisappear { commitProfileEdits(explicit: false) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { commitProfileEdits(explicit: false) }
        }
        .confirmationDialog("profile.photo_dialog_title".localized, isPresented: $showingImageSource) {
            Button("profile.photo_choose_library".localized) {
                showingImagePicker = true
            }
            if profileImage != nil {
                Button("profile.photo_delete".localized, role: .destructive) {
                    profileImage = nil
                    try? FileManager.default.removeItem(at: UserProfile.profilePhotoURL)
                    // v1.2 (2026-06 audit V9): 사진 삭제도 프로필 변경이다 — updatedAt을 갱신하고
                    //   즉시 클라우드에 반영해야 서버의 stale CKAsset이 제거되고(toCKRecord nil 전파),
                    //   타 기기들도 "더 최신 프로필 = 사진 없음"을 채택해 로컬 사진을 지운다.
                    //   이게 없으면 다음 fullSync 때 서버 사진이 로컬로 부활했다.
                    UserProfile.load().save()   // updatedAt bump → last-writer-wins가 삭제 의도를 운반
                    vm.syncProfileToCloud()
                }
            }
            Button("common.cancel".localized, role: .cancel) {}
        }
        .sheet(isPresented: $showingImagePicker) {
            ProfileImagePicker(image: $profileImage)
        }
        // v4.0.6: 사진 선택 즉시 CloudKit 업로드 (Save 버튼 안 누르고 폰 바꿔도 사진 복원)
        .onChange(of: profileImage) { _, newImage in
            // v1.1.4 (2026-07): 진입 시 onAppear 로드가 유발한 첫 변경은 무시 — 저장/실제 사진선택 때만 업로드.
            if suppressInitialPhotoSync { suppressInitialPhotoSync = false; return }
            guard newImage != nil else { return }
            // ProfileImagePicker가 이미 UserProfile.saveProfilePhoto()로 디스크 저장 완료
            // v1.2 (2026-06 audit V9): 사진 변경 시 updatedAt도 bump — 사진의 디스크 반영이 이제
            //   "더 최신 클라우드 프로필 채택" 시점에만 일어나므로(from(record:) 디스크 부작용 제거),
            //   timestamp를 올리지 않으면 타 기기가 새 사진을 영영 채택하지 않는다.
            UserProfile.load().save()
            // 여기서 추가로 CloudKit 업로드 트리거
            vm.syncProfileToCloud()
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("button.done".localized) {
                    focusedField = nil
                }
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.depthAdaptive)
            }
        }
    }

    // MARK: - Sign Out (로그아웃 — 가역, 계정 삭제와 분리)

    /// v1.1.4 (2026-07 실기기 피드백): 구독 중인 사용자도 프로필에서 로그아웃 가능.
    ///   중립 카드(삭제와 달리 위험색 아님) + 확인 다이얼로그. RootView가 SignInView로 자동 전환.
    private var signOutSection: some View {
        Button {
            showSignOutConfirmation = true
        } label: {
            HStack(spacing: DiveSpacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous)
                        .fill(DiveColors.iphoneMuted)
                        .frame(width: 44, height: 44)
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .font(.system(.body, weight: .semibold))
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                }
                Text("paywall.exit_confirm".localized)   // "로그아웃"
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                Spacer()
            }
            .padding(DiveSpacing.lg)
            .background(DiveColors.iphoneCard)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                    .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("paywall.exit_confirm".localized))
    }

    // MARK: - v4.0.5: Danger Zone (계정 삭제)

    /// 프로필 페이지 하단의 계정 삭제 섹션.
    /// Apple Guideline 5.1.1(v): SIWA 사용 앱은 계정 삭제 옵션 필수.
    /// "Danger zone" 시각 패턴: 빨간 외곽선 + 명확한 경고 + 별도 페이지로 navigate.
    private var dangerZoneSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            listSectionHeader("settings.danger_zone".localized)

            // P1 fix: 카드를 라벨로, NavigationLink는 숨긴 배경에 둬 네이티브 셰브런 제거.
            HStack(spacing: DiveSpacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                        .fill(DiveColors.statRose.opacity(0.15))
                        .frame(width: 44, height: 44)
                    Image(systemName: "trash.fill")
                        .font(.system(.body, weight: .semibold))
                        .foregroundColor(DiveColors.statRose)
                }

                VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                    Text("settings.delete_account".localized)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.statRose)
                    Text("settings.delete_account_desc".localized)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
            }
            .padding(DiveSpacing.lg)
            .background(DiveColors.iphoneCard)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                    .stroke(DiveColors.statRose.opacity(0.35), lineWidth: 1)
            )
            .background(
                NavigationLink(destination: AccountDeletionView(viewModel: vm)) { EmptyView() }
                    .opacity(0)
            )
        }
        .padding(.top, DiveSpacing.lg)
    }

    private func saveProfile() {
        focusedField = nil
        let feedback = commitProfileEdits(explicit: true)

        // 프로필 사진 저장
        if let image = profileImage, let data = image.jpegData(compressionQuality: 0.8) {
            UserProfile.saveProfilePhoto(data)
        }

        // 2.2 (§17-2 리뷰): 실제로 쓴 결과를 보인다 — 데이터 접근이 닫혀 아무것도 쓰지 않았는데 '저장됨'이 뜨던 것.
        saveFeedback = feedback
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            saveFeedback = nil
        }
    }

    /// 2.2 (§17-2): 이 화면이 소유한 필드 중 바꾼 것만, 유효한 값만 디스크의 최신 프로필에 합쳐 저장한다(ProfileEditCommit).
    ///   데이터 접근이 닫혀 있으면(로그아웃·계정 삭제·다른 소유자) 쓰지 않는다. 자동 저장은 바꾼 것이 있을 때만,
    ///   저장 버튼(explicit)은 기존처럼 언제나 저장·동기화한다. 반환값은 저장 버튼이 보일 결과(자동 저장은 버린다).
    @discardableResult
    private func commitProfileEdits(explicit: Bool) -> ProfileSaveFeedback {
        let ready = vm.captureDataWorkContext() != nil
        let feedback = ProfileSaveFeedback.after(
            dataAccessReady: ready,
            rejected: ProfileEditCommit.invalidFields(draft: profile, baseline: baseline, screen: .profile))
        guard explicit ? ready
                       : ProfileEditCommit.shouldAutoCommit(dataAccessReady: ready, draft: profile,
                                                            baseline: baseline, screen: .profile) else { return feedback }
        // 저장 전 최신 프로필을 가져와서 이 뷰에서 수정하지 않는 필드를 보존
        let latest = ProfileEditCommit.merged(draft: profile, into: UserProfile.load(),
                                              baseline: baseline, screen: .profile)
        latest.save()
        profile = latest
        baseline = latest
        // iCloud 자동 백업
        vm.syncProfileToCloud()
        return feedback
    }

    private func inputRow(label: String, text: Binding<String>, placeholder: String, field: ProfileField) -> some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            Text(label)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
            TextField(placeholder, text: text)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelPrimary)
                .focused($focusedField, equals: field)
                .submitLabel(.done)
                .onSubmit { focusedField = nil }
                .padding(DiveSpacing.md)
                .background(DiveColors.iphoneElevated)
                .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
                .overlay(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm).stroke(DiveColors.iphoneCardBorder, lineWidth: 1))
        }
        .glassCard()
    }

    private func pickerRow<Content: View>(label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(label)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelPrimary)
            Spacer()
            content()
        }
        .glassCard()
    }
}

// MARK: - Safety Settings (Figma: 안전 — 비상연락처 및 보험정보)

/// v2.0.1 (감사 P2): 응급 통화 행의 공통 라벨 — 사용자 입력 번호와 지역 번호가 같은 모양을 쓴다.
@ViewBuilder
private func emergencyCallLabel(title: String, number: String) -> some View {
    HStack(spacing: DiveSpacing.md) {
        ZStack {
            RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                .fill(DiveColors.ndlDanger.opacity(0.15))
                .frame(width: 44, height: 44)
            Image(systemName: "phone.fill")
                .font(.body)
                .foregroundColor(DiveColors.ndlDanger)
        }
        VStack(alignment: .leading, spacing: DiveSpacing.xs) {
            // v2.1 (2026-09-22, 전체 점검): lineLimit(1) 제거 — 제목 끝의 지역 코드('(RU)')가 이 행이
            //   어느 나라 번호를 거는지 확인하는 유일한 단서인데, ru/pl/nl(375pt에서는 es/it도)에서
            //   'Местная экстренная служ…'로 바로 그 부분이 잘렸다. 폭이 모자라면 줄바꿈한다.
            Text(title)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text(number)
                .font(DiveTypography.Phone.unitText)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .lineLimit(1)
        }
        Spacer()
        // 통화 어포던스 — 탭 가능함을 명시
        Image(systemName: "phone.arrow.up.right.fill")
            .font(.system(.subheadline, weight: .semibold))
            .foregroundColor(DiveColors.ndlDanger)
    }
    .glassCard()
}

struct SafetySettingsView: View {
    @ObservedObject var vm: iPhoneDiveViewModel

    @State private var profile = UserProfile.load()
    /// 2.2 (§17-2): 화면을 열 때 디스크에 있던 값 — 떠날 때 '바꾼 필드'를 가르는 기준(ProfileEditCommit).
    @State private var baseline = UserProfile.load()
    @Environment(\.scenePhase) private var scenePhase
    /// 2.2 (§17-2 리뷰): 저장 버튼의 결과. '저장됨'은 바꾼 것이 모두 쓰였을 때만 뜬다(ProfileSaveFeedback).
    @State private var saveFeedback: ProfileSaveFeedback? = nil
    /// 완료 색(successProminent)은 바꾼 것이 모두 쓰였을 때만.
    private var showSaveConfirmation: Bool { saveFeedback == .saved }

    /// 2.2 (§17-2): 바꾼 응급번호가 저장할 수 없는 값인가 — 필드 아래에 이유를 보이고, 저장하지 않는다.
    ///   저장 규칙과 같은 판정(ProfileEditCommit.invalidFields)이라, 안내가 뜨는 값과 저장되지 않는 값이 어긋나지 않는다.
    ///   화면을 열 때 디스크에 있던 값(옛 빌드가 쓴 번호)을 그대로 두면 안내하지 않는다.
    private var emergencyNumberInvalid: Bool {
        ProfileEditCommit.invalidFields(draft: profile, baseline: baseline, screen: .safety).contains(.emergencyNumber)
    }
    @FocusState private var focusedField: SafetyField?

    private enum SafetyField: Hashable {
        case emergencyNumber, insuranceProvider, insuranceNumber, medicalNotes
    }

    var body: some View {
        // P1: 네이티브 grouped List. 토글/값 바인딩은 모두 그대로 유지(기능 동일).
        List {
            // Emergency warning banner
            Section {
                HStack(alignment: .top, spacing: DiveSpacing.md) {
                    Image(systemName: "sos.circle.fill")
                        .font(.title2)
                        .foregroundColor(DiveColors.ndlDanger)

                    VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                        Text("settings.safety_sos_title".localized)
                            .font(DiveTypography.Phone.label)
                            .foregroundColor(DiveColors.iphoneLabelPrimary)
                        Text("settings.safety_sos_desc".localized)
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                            .lineSpacing(2)
                    }
                }
                .padding(DiveSpacing.lg)
                .background(DiveColors.ndlDanger.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
                .overlay(RoundedRectangle(cornerRadius: DiveColors.cardRadius).stroke(DiveColors.ndlDanger.opacity(0.2), lineWidth: 1))
                .diveListRow()
            }

            // Emergency contacts
            Section {
                VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                    Text("settings.safety_emergency_number".localized)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                    // v2.1 (2026-09-22, 전체 점검): 자리표시자는 중립 문구('전화번호'). 종전에는
                    //   `settings.safety_local_emergency_number`(앱 언어로 해석되는 번호 — en '911')를 걸어,
                    //   호주의 영어 사용자가 바로 아래 '지역 긴급 전화 (AU) 000' 행 위에서 '911'을 제안받았다.
                    //   v2.0.1이 통화 행을 지역 기준(EmergencyNumbers)으로 옮길 때 이 자리만 남았다 —
                    //   회색 자리표시자는 저장된 기본값으로 오인되기 쉽다.
                    TextField("settings.profile_emergency_placeholder".localized, text: $profile.emergencyNumber)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                        .keyboardType(.phonePad)
                        .focused($focusedField, equals: .emergencyNumber)
                        .padding(DiveSpacing.md)
                        .background(DiveColors.iphoneElevated)
                        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
                        .overlay(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm).stroke(DiveColors.iphoneCardBorder, lineWidth: 1))
                    // 2.2 (§17-2): 치다 만 번호('+8')는 저장하지 않는다 — 그 이유를 필드 바로 아래에 적는다(떠나도 저장된 번호는 그대로).
                    if emergencyNumberInvalid {
                        Text("settings.safety_emergency_number_invalid".localized)
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .glassCard()
                .diveListRow()

                // v2.0.1 (감사 P2, 오너 결정): 응급번호를 **앱 언어가 아니라 기기 지역**에서 유도한다.
                //
                //   종전에는 `settings.safety_local_emergency_number`.localized를 그대로 걸었다. 그런데
                //   `.localized`는 NSLocalizedString 순수 래퍼라 **번들 언어**로만 해석된다 — 위치와 무관하다.
                //   그래서 한국어로 쓰는 다이버가 이집트에서 이 행을 탭하면 119를 걸었고, 라벨은
                //   '지역 긴급 전화'라고 주장했다. 게다가 사용자가 직접 입력한 번호에는 통화 경로가 없었다.
                //
                //   지역을 모르거나 표에 없으면 **번호를 지어내지 않고 행 자체를 감춘다**(EmergencyNumbers).
                //   안전 인접 표시에서 틀린 확신보다 침묵이 낫다.

                // 1) 사용자가 입력한 번호가 첫 번째 통화 어포던스다 — 앱이 아는 유일한 '그 사람의' 번호인데
                //    종전에는 저장·CloudKit 동기화만 되고 탭해서 걸 수단이 아예 없었다.
                if !profile.emergencyNumber.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button {
                        // v2.0.2: RFC 3966의 opaque 형태(`tel:` — `//` 없음)를 쓴다. 종전 `tel://`는
                        //   번호를 authority(host) 자리에 넣는 형태라, 국제 표기의 맨 앞 `+`가 호스트
                        //   파서를 탄다. opaque 형태에서는 `+`가 path에 놓여(RFC 3986 sub-delim) 그
                        //   경로 자체가 없다 — Apple 'Phone Links' 문서의 형태이기도 하다.
                        //   여기서 URL이 nil이 되면 응급 통화 버튼이 조용히 아무것도 하지 않는다.
                        let digits = EmergencyNumbers.dialDigits(profile.emergencyNumber)
                        if !digits.isEmpty, let url = URL(string: "tel:\(digits)") {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        emergencyCallLabel(title: "settings.safety_emergency_number".localized,
                                           number: profile.emergencyNumber)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("settings.safety_emergency_number".localized))
                    .accessibilityHint(Text(profile.emergencyNumber))
                    .diveListRow()
                }

                // 2) 기기 지역의 응급번호. 지역 코드를 함께 보여줘 사용자가 주장을 검증할 수 있게 한다.
                if let regionNumber = EmergencyNumbers.current {
                    let regionTitle = EmergencyNumbers.currentRegionCode.map {
                        "\("settings.safety_local_emergency".localized) (\($0))"
                    } ?? "settings.safety_local_emergency".localized
                    Button {
                        // v2.0.2: 위와 같은 이유로 opaque 형태(`tel:`). 표의 지역 번호는 전부 `+` 없는
                        //   단축번호라 걸리는 숫자 자체는 그대로다(119 → tel:119).
                        let digits = EmergencyNumbers.dialDigits(regionNumber)
                        if !digits.isEmpty, let url = URL(string: "tel:\(digits)") {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        emergencyCallLabel(title: regionTitle, number: regionNumber)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(regionTitle))
                    .accessibilityHint(Text(regionNumber))
                    .diveListRow()
                }
            } header: {
                listSectionHeader("settings.safety_emergency_contacts".localized)
            }

            // Medical info
            Section {
                HStack {
                    Text("settings.safety_blood_type".localized)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                    Spacer()
                    Picker("", selection: $profile.bloodType) {
                        // v2.0.1 (감사 P2): '미설정'으로 되돌릴 수단 — cert 피커의 선례와 같은 tag "".
                        //   이게 없어서, 한 번도 고른 적 없는 기본값 'A+'를 지울 방법이 없었다.
                        Text("cert.none".localized).tag("")
                        ForEach(["A+", "A-", "B+", "B-", "AB+", "AB-", "O+", "O-"], id: \.self) { type in
                            Text(type).tag(type)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(DiveColors.depthAdaptive)
                }
                .glassCard()
                .diveListRow()

                VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                    Text("settings.safety_medical_notes".localized)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                    TextField("settings.safety_medical_placeholder".localized, text: $profile.medicalNotes, axis: .vertical)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                        .focused($focusedField, equals: .medicalNotes)
                        .lineLimit(3...6)
                        .padding(DiveSpacing.md)
                        .background(DiveColors.iphoneElevated)
                        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
                        .overlay(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm).stroke(DiveColors.iphoneCardBorder, lineWidth: 1))
                }
                .glassCard()
                .diveListRow()
            } header: {
                listSectionHeader("settings.safety_medical_info".localized)
            }

            // Insurance
            Section {
                VStack(spacing: DiveSpacing.sm) {
                    inputField(label: "settings.safety_insurance_provider".localized, text: $profile.insuranceProvider, placeholder: "DAN, PADI Travel...", field: .insuranceProvider)
                    inputField(label: "settings.safety_insurance_number".localized, text: $profile.insuranceNumber, placeholder: "settings.safety_insurance_placeholder".localized, field: .insuranceNumber)
                }
                .diveListRow()
            } header: {
                listSectionHeader("settings.safety_insurance".localized)
            }

            // Save button
            Section {
                Button(action: saveSafety) {
                    HStack(spacing: DiveSpacing.sm) {
                        Image(systemName: saveFeedback?.symbolName ?? "square.and.arrow.down")
                            .font(.body)
                        Text(saveFeedback?.labelKey.localized ?? "button.save".localized)
                            .font(DiveTypography.Phone.cardTitle)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, DiveSpacing.lg)
                    .background(showSaveConfirmation ? DiveColors.successProminent : DiveColors.accentProminent)   // v2.1: 다크에서 흰 글자 1.9:1이던 statEmerald 대신
                    .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
                }
                .pressAnimation()
                .animation(.easeInOut(duration: 0.3), value: saveFeedback)
                .diveListRow()
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .navigationTitle(Text("settings.safety".localized))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // 다른 뷰(Profile 등)에서 저장한 최신 데이터 반영
            profile = UserProfile.load()
            baseline = profile
        }
        // 2.2 (오너 결정 §17-2): Back·탭 전환으로 떠날 때와 앱이 백그라운드로 갈 때 편집을 저장한다(유효한 값만).
        .onDisappear { commitSafetyEdits(explicit: false) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { commitSafetyEdits(explicit: false) }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("button.done".localized) {
                    focusedField = nil
                }
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.depthAdaptive)
            }
        }
    }

    private func saveSafety() {
        focusedField = nil
        // 2.2 (§17-2 리뷰): 실제로 쓴 결과를 보인다 — 응급번호가 거절됐거나 데이터 접근이 닫혀 있는데 '저장됨'이 뜨던 것.
        saveFeedback = commitSafetyEdits(explicit: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            saveFeedback = nil
        }
    }

    /// 2.2 (§17-2): 이 화면이 소유한 필드 중 바꾼 것만, 유효한 값만 디스크의 최신 프로필에 합쳐 저장한다(ProfileEditCommit).
    ///   데이터 접근이 닫혀 있으면 쓰지 않는다. 저장하지 못한 응급번호는 필드에 그대로 남겨 안내 문구와 함께 고칠 수 있게 한다.
    ///   반환값은 저장 버튼이 보일 결과(자동 저장은 버린다).
    @discardableResult
    private func commitSafetyEdits(explicit: Bool) -> ProfileSaveFeedback {
        let ready = vm.captureDataWorkContext() != nil
        let invalid = ProfileEditCommit.invalidFields(draft: profile, baseline: baseline, screen: .safety)
        let feedback = ProfileSaveFeedback.after(dataAccessReady: ready, rejected: invalid)
        guard explicit ? ready
                       : ProfileEditCommit.shouldAutoCommit(dataAccessReady: ready, draft: profile,
                                                            baseline: baseline, screen: .safety) else { return feedback }
        // 저장 전 최신 프로필을 가져와서 이 뷰에서 수정하지 않는 필드를 보존
        let latest = ProfileEditCommit.merged(draft: profile, into: UserProfile.load(),
                                              baseline: baseline, screen: .safety)
        latest.save()
        var shown = latest
        if invalid.contains(.emergencyNumber) { shown.emergencyNumber = profile.emergencyNumber }
        profile = shown
        baseline = latest
        // iCloud 자동 백업
        vm.syncProfileToCloud()
        return feedback
    }

    private func inputField(label: String, text: Binding<String>, placeholder: String, field: SafetyField) -> some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            Text(label)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
            TextField(placeholder, text: text)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelPrimary)
                .focused($focusedField, equals: field)
                .submitLabel(.done)
                .onSubmit { focusedField = nil }
                .padding(DiveSpacing.md)
                .background(DiveColors.iphoneElevated)
                .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
                .overlay(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm).stroke(DiveColors.iphoneCardBorder, lineWidth: 1))
        }
        .glassCard()
    }
}

// MARK: - App Info (앱 정보 — 버전(번들에서 동적), 라이센스, 지원)

struct AppInfoView: View {
    @ObservedObject var vm: iPhoneDiveViewModel
    @State private var showingMailError = false

    // Hidden developer mode — 라이센스 7회 탭으로 활성화
    @State private var licenseTapCount = 0
    @AppStorage("developerModeUnlocked") private var developerModeUnlocked = false
    @State private var showDevToast = false

    var body: some View {
        // P1: 네이티브 grouped List. 앱 아이콘 헤더/정보 항목/개발자 모드/링크 섹션.
        List {
            // App icon + version
            Section {
                VStack(spacing: DiveSpacing.md) {
                    // v1.1.4 (2026-07 리뷰): 그라데이션 아이콘 → 실제 브랜드 로고(홈/사인인과 일관, de-gradient).
                    Image("DiveCoreLogo")
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 80, height: 80)
                        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: DiveColors.cardRadius, style: .continuous)
                                .stroke(DiveColors.iphoneCardBorder, lineWidth: 0.5)
                        )
                        .accessibilityHidden(true)

                    Text("app.name".localized)
                        .font(DiveTypography.Phone.screenTitle)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)

                    Text("v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""))")
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, DiveSpacing.lg)
                .diveListRow()
            }

            // Info items
            Section {
                // License row — 7회 탭 시 개발자 모드 활성화
                infoRow(icon: "doc.text.fill", label: "settings.app_license".localized, value: "JUSEONG KIM")
                    .onTapGesture {
                        licenseTapCount += 1
                        if licenseTapCount >= 7 && !developerModeUnlocked {
                            developerModeUnlocked = true
                            showDevToast = true
                            let generator = UINotificationFeedbackGenerator()
                            generator.notificationOccurred(.success)
                            // v1.1.4 (2026-06): 개발자모드 해제 즉시 워치에 동기화 → 워치가 다음 다이브부터
                            //   진단 CSV 수집을 켜, 실기기(Release)에서도 로그를 모아 iPhone으로 보낼 수 있게 한다.
                            WatchConnectivityManager.shared.syncDeveloperMode()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                showDevToast = false
                            }
                        } else if licenseTapCount >= 4 && !developerModeUnlocked {
                            // 4회 이상부터 남은 횟수 힌트 햅틱
                            let generator = UIImpactFeedbackGenerator(style: .light)
                            generator.impactOccurred()
                        }
                    }
                    .diveListRow()

                infoRow(icon: "cpu", label: "settings.app_algorithm".localized, value: "Bühlmann ZHL-16C")
                    .diveListRow()
                infoRow(icon: "applewatch", label: "settings.app_watch_support".localized, value: "Apple Watch Ultra")
                    .diveListRow()
            }

            // Developer mode — 활성화 시에만 표시
            if developerModeUnlocked {
                Section {
                    // P1 fix: 카드를 라벨로, NavigationLink는 숨긴 배경에 둬 네이티브 셰브런 제거.
                    HStack(spacing: DiveSpacing.md) {
                        ZStack {
                            RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                                .fill(DiveColors.statAmber.opacity(0.15))
                                .frame(width: 44, height: 44)
                            Image(systemName: "wrench.and.screwdriver.fill")
                                .font(.body)
                                .foregroundColor(DiveColors.statAmber)
                        }

                        // v2.1 (2026-09-22, 전체 점검): 개발자 모드는 Release에서 어느 언어로든 켜지는데, 진입 행·토스트·
                        //   끄기 버튼이 영어/한국어 하드코딩이었다 — 특히 유일한 '끄기' 행이 한국어라, 다른 언어
                        //   사용자는 워치의 매 다이브 10 Hz 진단 CSV를 끌 방법을 읽을 수 없었다(되돌릴 수 있어야 한다는 규약).
                        //   부제의 'mock data'도 뺐다 — 모의 로그 도구는 #if DEBUG 전용이라 Release에는 없다.
                        VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                            Text("settings.dev_options".localized)
                                .font(DiveTypography.Phone.body)
                                .foregroundColor(DiveColors.iphoneLabelPrimary)
                            Text("settings.dev_options_desc".localized)
                                .font(DiveTypography.Phone.caption)
                                .foregroundColor(DiveColors.iphoneLabelTertiary)
                        }

                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                    }
                    .glassCard()
                    .background(
                        NavigationLink {
                            DeveloperDebugView(vm: vm)
                        } label: { EmptyView() }
                        .opacity(0)
                    )
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .diveListRow()
                }
            }

            // Links
            Section {
                // Privacy Policy
                // P1 fix: 카드를 라벨로, NavigationLink는 숨긴 배경에 둬 이중 셰브런/폭 축소 제거.
                linkRowContent(icon: "lock.shield.fill", label: "settings.app_privacy".localized)
                    .background(
                        NavigationLink {
                            PrivacyPolicyView()
                        } label: { EmptyView() }
                        .opacity(0)
                    )
                    .diveListRow()

                // Safety Disclaimer
                linkRowContent(icon: "exclamationmark.shield.fill", label: "settings.app_terms".localized)
                    .background(
                        NavigationLink {
                            SafetyDisclaimerDetailView()
                        } label: { EmptyView() }
                        .opacity(0)
                    )
                    .diveListRow()

                // Help & Support — opens support contact (mailto)
                // P1 fix: 비활성 행이었음. 형제 행(개인정보처리방침)과 동일하게 카드를 라벨로 두고
                //         숨긴(opacity-0) 버튼을 배경에 깔아 카드 모양/폭을 일치시킨다.
                linkRowContent(icon: "questionmark.circle.fill", label: "settings.app_help".localized)
                    .background(
                        Button {
                            // v1.2 audit fix: mailto 핸들러가 없는 기기에서 조용히 무반응이던 것 →
                            //                 실패 시 기존 '메일 미설정' 알럿 재사용
                            UIApplication.shared.open(AppConfig.URLs.support) { success in
                                if !success { showingMailError = true }
                            }
                        } label: { EmptyView() }
                        .opacity(0)
                    )
                    .diveListRow()

                // v1.1.4 (2026-07): '앱 평가'·'피드백 보내기' 행 제거 — 피드백은 기타 섹션의 단일 진입점
                //   (FeedbackView)으로 통합(앱 동작·에러 진단 로그 + 다이브 로그 첨부 포함). 여기선 문의만 유지.
            } header: {
                listSectionHeader("settings.app_links".localized)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .navigationTitle(Text("settings.app_info".localized))
        .navigationBarTitleDisplayMode(.inline)
        .alert("settings.app_feedback".localized, isPresented: $showingMailError) {
            Button("common.ok".localized, role: .cancel) { }
        } message: {
            Text("settings.mail_not_configured".localized)
        }
        .overlay(alignment: .top) {
            if showDevToast {
                HStack(spacing: DiveSpacing.sm) {
                    Image(systemName: "wrench.and.screwdriver.fill")
                        .foregroundColor(DiveColors.statAmber)
                    Text("settings.dev_mode_activated".localized)
                        .font(DiveTypography.Phone.label)
                        .foregroundColor(.white)
                }
                .padding(.horizontal, DiveSpacing.lg)
                .padding(.vertical, DiveSpacing.sm)
                .background(.black.opacity(0.75))
                .clipShape(Capsule())
                .padding(.top, DiveSpacing.xxxl)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: developerModeUnlocked)
        // v2.0.1 (감사 P3): 개발자 모드를 끄면 탭 카운터도 리셋한다.
        //   종전에는 카운터가 7에 머물러, DeveloperDebugView에서 끄고 돌아온 직후 라이선스 행을
        //   **한 번만** 더 탭해도 8 >= 7로 다시 켜졌다(워치의 10 Hz 진단 CSV까지 재활성).
        //   이 화면을 벗어났다 오면 @State가 재생성돼 0이 되므로 창은 좁지만,
        //   '끄기는 되돌릴 수 있어야 한다'는 규약에 구멍을 남겨두지 않는다.
        .onChange(of: developerModeUnlocked) { _, unlocked in
            if !unlocked { licenseTapCount = 0 }
        }
        .animation(.easeInOut(duration: 0.3), value: showDevToast)
    }

    // v1.1.4 (2026-07 리뷰): 무지개 아이콘 색 제거 → 중립 글리프(iphoneLabelSecondary) + 미세 배지.
    //   ProfileTabView 설정 행과 동일 규칙(색은 의미 있을 때만). 정보 행이라 색이 의미 없음.
    private func infoRow(icon: String, label: String, value: String) -> some View {
        HStack(spacing: DiveSpacing.md) {
            ZStack {
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous)
                    .fill(DiveColors.iphoneMuted)
                    .frame(width: 44, height: 44)
                Image(systemName: icon)
                    .font(.system(.body, weight: .medium))
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
            }

            Text(label)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelPrimary)

            Spacer()

            Text(value)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
        }
        .glassCard()
    }

    private func linkRowContent(icon: String, label: String) -> some View {
        HStack(spacing: DiveSpacing.md) {
            // v2: info 행과 동일한 44×44 중립 배지 — 인접 섹션 간 아이콘 컬럼 일치.
            ZStack {
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous)
                    .fill(DiveColors.iphoneMuted)
                    .frame(width: 44, height: 44)
                Image(systemName: icon)
                    .font(.system(.body, weight: .medium))
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
            }

            Text(label)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelPrimary)

            Spacer()

            Image(systemName: "chevron.right")
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
        }
        .padding(DiveSpacing.lg)
        .background(DiveColors.iphoneCard)
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: DiveColors.cardRadius).stroke(DiveColors.iphoneCardBorder, lineWidth: 1))
    }
}

// MARK: - Feedback Mail Composer

// MARK: - Profile Image Picker (UIKit Bridge)

struct ProfileImagePicker: UIViewControllerRepresentable {
    @Binding var image: UIImage?
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.delegate = context.coordinator
        picker.sourceType = .photoLibrary
        picker.allowsEditing = true
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: ProfileImagePicker

        init(_ parent: ProfileImagePicker) {
            self.parent = parent
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let edited = info[.editedImage] as? UIImage {
                parent.image = edited
                // 즉시 저장
                if let data = edited.jpegData(compressionQuality: 0.8) {
                    UserProfile.saveProfilePhoto(data)
                }
            } else if let original = info[.originalImage] as? UIImage {
                parent.image = original
                if let data = original.jpegData(compressionQuality: 0.8) {
                    UserProfile.saveProfilePhoto(data)
                }
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}

// MARK: - Developer Debug View (Hidden — 앱 정보 > 라이센스 7회 탭으로 접근)

struct DeveloperDebugView: View {
    @ObservedObject var vm: iPhoneDiveViewModel
    // v1.1.7 (2026-09 감사): 개발자모드는 '라이선스 행 7회 탭'으로 켜지지만 끄는 경로가 어디에도 없어
    //   Release에서 한 번 켜지면 영구했다. 이 플래그는 워치로 동기화돼 매 다이빙 10Hz 진단 CSV 수집을
    //   활성화하므로(배터리·I/O), 실수로 켠 사용자가 스스로 되돌릴 수 있어야 한다.
    @AppStorage("developerModeUnlocked") private var developerModeUnlocked = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // P1: 네이티브 grouped List. 디버그 행/상태 카드는 섹션으로 배치(동작 동일).
        List {
            // Header
            Section {
                VStack(spacing: DiveSpacing.md) {
                    Image(systemName: "wrench.and.screwdriver.fill")
                        .font(.largeTitle)
                        .foregroundColor(DiveColors.statAmber)

                    // v2.1 (2026-09-22, 전체 점검): 헤더·끄기 행을 번역 키로(AppInfoView 진입 행 주석 참조).
                    Text("settings.dev_options".localized)
                        .font(DiveTypography.Phone.screenTitle)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)

                    Text("settings.dev_tools_subtitle".localized)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, DiveSpacing.lg)
                .diveListRow()
            }

            // ── 개발자 모드 끄기 (되돌릴 수 있는 경로) ──
            Section {
                Button(role: .destructive) {
                    developerModeUnlocked = false
                    // 워치도 즉시 되돌려 다음 다이브부터 10Hz 진단 수집이 꺼지게 한다.
                    WatchConnectivityManager.shared.syncDeveloperMode()
                    dismiss()
                } label: {
                    debugRow(
                        icon: "lock.fill",
                        label: "settings.dev_mode_off".localized,
                        subtitle: "settings.dev_mode_off_desc".localized,
                        color: DiveColors.statAmber
                    )
                }
                .diveListRow()
            }

            // v1.1.6 (릴리스 위생): 모의 로그 주입(실 로그북/iCloud 오염) + 가짜 No-Fly Live Activity(안전 오인 소지)는
            //   DEBUG 전용으로 제한. 실기기 진단은 아래 'Watch Debug Logs' 뷰어로 유지(개발자모드 CSV 수집 의도 보존).
            #if DEBUG
            // ── Test Dive Log ──
            Section {
                Button {
                    vm.addMockLog()
                } label: {
                    debugRow(
                        icon: "plus.circle",
                        label: "테스트 다이빙 추가",
                        subtitle: "스쿠버/프리다이빙 모의 로그 생성",
                        color: DiveColors.statCyan
                    )
                }
                .buttonStyle(.plain)
                .diveListRow()
            } header: {
                listSectionHeader("DIVE LOG TEST")
            }

            // ── No-Fly Live Activity ──
            Section {
                // P1 fix: 카드를 라벨로, NavigationLink는 숨긴 배경에 둬 네이티브 셰브런 제거.
                debugRow(
                    icon: "airplane",
                    label: "Test No-Fly (2분)",
                    subtitle: "2분 카운트다운 — 빠른 확인용",
                    color: DiveColors.statAmber
                )
                .background(
                    NavigationLink {
                        DebugNoFlyTestView(testDuration: 120, maxDepth: 25.0, diveDuration: 2400)
                    } label: { EmptyView() }
                    .opacity(0)
                )
                .diveListRow()

                debugRow(
                    icon: "airplane.departure",
                    label: "Test No-Fly (12시간)",
                    subtitle: "실제 다이빙 시나리오 시뮬레이션",
                    color: DiveColors.statRose
                )
                .background(
                    NavigationLink {
                        DebugNoFlyTestView(testDuration: 12 * 3600, maxDepth: 30.0, diveDuration: 3600)
                    } label: { EmptyView() }
                    .opacity(0)
                )
                .diveListRow()
            } header: {
                listSectionHeader("NO-FLY LIVE ACTIVITY")
            }
            #endif

            // ── Debug Logs ──
            Section {
                // P1 fix: 카드를 라벨로, NavigationLink는 숨긴 배경에 둬 네이티브 셰브런 제거.
                // v2.1 (2026-09-23): 이 섹션만 #if DEBUG 밖이라 Release(라이선스 7회 탭)에서도 열린다.
                //   여는 화면(DebugLogsView)은 14개 로케일이 전부 번역돼 있는데 진입 행·헤더만 영어로 남아 있었다 → 번역 키로.
                debugRow(
                    icon: "doc.text.fill",
                    label: "settings.dev_watch_logs".localized,
                    subtitle: "settings.dev_watch_logs_desc".localized,
                    color: DiveColors.statBlue
                )
                .background(
                    NavigationLink {
                        DebugLogsView()
                    } label: { EmptyView() }
                    .opacity(0)
                )
                .diveListRow()
            } header: {
                listSectionHeader("settings.dev_logs_section".localized)
            }

            // 페어링된 워치의 수심 경로 진단 — 피드백 첨부(divecore_diag.txt)의 'Watch' 블록과 같은 영어 진단 텍스트다.
            Section {
                // 2.2.2 (160): 워치 앱 버전 한 줄 — 첨부의 'Watch app' 줄과 같은 값. 워치 앱이 아이폰 앱보다 옛 버전인지 여기서도 보인다.
                Text(PairedWatchAppVersion.attachmentLine(WatchConnectivityManager.shared.pairedWatchAppVersion))
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .diveListRow()
                Text(PairedWatchDepthDiagnostics.feedbackBlock(PairedWatchDepthDiagnostics.load()))
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .diveListRow()
            }

            // Current status
            // v1.1.5 (릴리스 위생): 이 카드는 진행 중인 실제 No-Fly Live Activity를 확인 절차 없이
            //   종료(endActivity)하는 파괴적 버튼을 포함한다. 개발자 모드는 Release에서도 열리므로
            //   호기심에 연 사용자가 실제 안전 리마인더(카드/위젯/알림)를 한 번에 소거할 수 있어 DEBUG 전용으로 제한.
            #if DEBUG
            Section {
                DebugNoFlyStatusCard()
                    .diveListRow()
            } header: {
                listSectionHeader("CURRENT STATUS")
            }
            #endif
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .navigationTitle(Text("settings.dev_options".localized))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func debugRow(icon: String, label: String, subtitle: String, color: Color) -> some View {
        HStack(spacing: DiveSpacing.md) {
            ZStack {
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                    .fill(color.opacity(0.15))
                    .frame(width: 44, height: 44)
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundColor(color)
            }

            VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                Text(label)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                Text(subtitle)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
        }
        .glassCard()
    }
}

/// No-Fly 테스트 실행 뷰 (2분 / 12시간 공용)
struct DebugNoFlyTestView: View {
    let testDuration: TimeInterval
    let maxDepth: Double
    let diveDuration: Int

    @State private var started = false

    private var durationLabel: String {
        if testDuration < 3600 {
            return "\(Int(testDuration / 60))분"
        } else {
            return "\(Int(testDuration / 3600))시간"
        }
    }

    var body: some View {
        VStack(spacing: DiveSpacing.xxl) {
            Image(systemName: testDuration < 3600 ? "airplane" : "airplane.departure")
                .font(.largeTitle)
                .foregroundColor(testDuration < 3600 ? DiveColors.statAmber : DiveColors.statRose)

            Text("No-Fly \(durationLabel) 테스트")
                .font(DiveTypography.Phone.cardTitle)
                .foregroundColor(DiveColors.iphoneLabelPrimary)

            Text("\(durationLabel) 카운트다운을 시작합니다.\nDynamic Island와 잠금화면에서 확인하세요.\n앱을 닫아도 카운트다운이 유지됩니다.")
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .multilineTextAlignment(.center)

            Button {
                NoFlyLiveActivityManager.shared.startNoFlyActivity(
                    maxDepth: maxDepth,
                    diveDuration: diveDuration,
                    noFlyUntil: Date().addingTimeInterval(testDuration)
                )
                started = true
                let generator = UINotificationFeedbackGenerator()
                generator.notificationOccurred(.success)
            } label: {
                Text(started ? "시작됨" : "테스트 시작 (\(durationLabel))")
                    .font(DiveTypography.Phone.cardTitle)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, DiveSpacing.lg)
                    .background(
                        RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                            .fill(started ? DiveColors.statEmerald : (testDuration < 3600 ? DiveColors.statAmber : DiveColors.statRose))
                    )
            }
            .disabled(started)

            if started {
                Button("즉시 종료") {
                    NoFlyLiveActivityManager.shared.endActivity()
                    started = false
                }
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.statRose)
            }

            Spacer()
        }
        .padding(.horizontal, DiveSpacing.xxl)
        .padding(.top, DiveSpacing.xxxl)
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .navigationTitle("No-Fly Test")
        .onAppear {
            // 이미 활성 상태면 started 표시
            if NoFlyLiveActivityManager.shared.isActive {
                started = true
            }
        }
    }
}

/// 현재 Live Activity 상태 표시 카드 — v1.1.5: 파괴적 종료 버튼 포함이라 DEBUG 전용(호출부도 #if DEBUG).
#if DEBUG
struct DebugNoFlyStatusCard: View {
    @ObservedObject private var manager = NoFlyLiveActivityManager.shared

    var body: some View {
        VStack(spacing: DiveSpacing.md) {
            HStack {
                Image(systemName: manager.isActive ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundColor(manager.isActive ? DiveColors.statEmerald : DiveColors.iphoneLabelTertiary)
                Text(manager.isActive ? "Live Activity 활성" : "Live Activity 비활성")
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                Spacer()
            }

            if manager.isActive {
                HStack {
                    VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                        Text("남은 시간")
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                        Text(formatRemaining(manager.remainingSeconds))
                            .font(DiveTypography.Phone.unitLarge)
                            .monospacedDigit()
                            .foregroundColor(DiveColors.statCyan)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: DiveSpacing.xs) {
                        Text("종료 시각")
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                        if let endDate = manager.noFlyEndDate {
                            Text(endDate, style: .time)
                                .font(DiveTypography.Phone.body)
                                .foregroundColor(DiveColors.iphoneLabelSecondary)
                        }
                    }
                }

                // End button
                Button {
                    NoFlyLiveActivityManager.shared.endActivity()
                } label: {
                    Text("Live Activity 종료")
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, DiveSpacing.sm)
                        .background(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm).fill(DiveColors.statRose))
                }
            }
        }
        .glassCard()
    }

    private func formatRemaining(_ seconds: Int) -> String {
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}
#endif

#Preview {
    ProfileTabView(viewModel: iPhoneDiveViewModel())
}
