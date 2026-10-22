import SwiftUI
import Charts

// MARK: - Dive Planner

/// 다이브 플래너 — v1.1.7 (2026-08): NDL·압력 그룹·반복 다이빙 계산을 **PADI RDP(미터법) 표**(RDPTable.swift)로 교체.
///
/// 이전(ZHL-16C + 사용자 GF High 스퀘어 근사)은 18m에서 24~40분, 30m에서 6~9분을 표시해
/// RDP(18m 56분 / 30m 20분)를 배운 다이버에게 "플래너가 이상하다"는 혼란을 줬다.
/// 플래너는 사전 계획 참고치이고 실제 다이빙의 권위 소스는 워치 실시간 엔진(ZHL-16C, 불변)이다.
/// - 수심/시간은 RDP 규칙대로 '같거나 다음 큰 값'으로 올림 (19m → 20m 열)
/// - 나이트록스는 등가 공기 수심(EAD)으로 공기 표 조회 (PADI 권장 방식 중 하나) + MOD 검사
/// - 반복 다이빙: 1차 다이빙 + 표층 휴식 → 휴식 후 그룹 → RNT/조정 NDL(Table 3) → 종료 그룹(TBT)
/// - RDP 규칙 경고: 안전 정지 필수(NDL 3그룹 이내·30m+), W/X 1h·Y/Z 3h 최소 휴식, 42m 비상 전용, 반복 40m 한계, 비상 감압
struct DivePlannerView: View {
    @ObservedObject var viewModel: iPhoneDiveViewModel

    @State private var plannedDepth: Double = 18.0

    /// 슬라이더가 다루는 '표시 단위' 값. 저장은 항상 미터다.
    /// v2.0 (2026-09, 전체 감사): 피트 사용자가 정수 피트에 착지하도록 표시 단위로 스텝을 밟게 한다.
    private var plannedDepthInDisplayUnit: Binding<Double> {
        Binding(
            get: {
                viewModel.settings.depthUnit == .feet
                    ? UnitConversion.depthInFeet(fromMeters: plannedDepth)
                    : plannedDepth
            },
            set: { newValue in
                plannedDepth = viewModel.settings.depthUnit == .feet
                    ? UnitConversion.depthInMeters(fromFeet: newValue)
                    : newValue
            }
        )
    }
    /// 이전 다이빙 수심도 표시 단위로 스텝을 밟는다 — 저장은 항상 미터다.
    /// v2.0.1 (감사 3라운드): v2.0이 목표 수심 슬라이더만 고치고 이쪽은 남겨 뒀다. 피트 사용자는
    ///   1 m 스텝이 16 → 20 → 23 ft로 뛰어 **60 ft에 도달할 수 없었다**(18 m = 59, 19 m = 62).
    ///   RDP 조회는 '같거나 다음 큰 값'(RDPTable:128-131)이라, 실제 60 ft 다이브를 59 ft로 넣으면
    ///   20 m 열 대신 18 m 열이 잡혀 RNT가 줄고 조정 NDL이 늘어난다 — 덜 보수적인 입력 오차다.
    private var previousDepthInDisplayUnit: Binding<Double> {
        Binding(
            get: {
                viewModel.settings.depthUnit == .feet
                    ? UnitConversion.depthInFeet(fromMeters: previousDepth)
                    : previousDepth
            },
            set: { newValue in
                previousDepth = viewModel.settings.depthUnit == .feet
                    ? UnitConversion.depthInMeters(fromFeet: newValue)
                    : newValue
            }
        )
    }
    @State private var plannedTime: Double = 40.0
    @State private var selectedGas: GasType = .air
    @State private var customO2: Int = 32

    // 반복 다이빙 (RDP Table 2/3)
    @State private var isRepetitive: Bool = false
    @State private var previousDepth: Double = 18.0
    @State private var previousTime: Double = 40.0
    @State private var surfaceIntervalMinutes: Double = 60.0

    var body: some View {
        ScrollView {
            VStack(spacing: DiveSpacing.xxl) {
                parametersCard
                gasSelectionCard
                repetitiveCard
                calculationResults
                profileChart
                warningsCard

                // Phase 5 (§C-3): DiveBrief 만들기 → Watch — 버전드 스냅샷, 표시 전용 v1.
                if UIRenewal.phase5DiveBrief {
                    diveBriefCard
                }
            }
            .padding()
            // v1.1.4 (2026-07 실기기 피드백): 하단 경고 카드가 커스텀 탭바에 너무 붙어 읽기 여유 부족 → 하단 여백 추가.
            //   그 커스텀 바는 스크롤 영역 끝 15pt를 덮고 있었다. Datum(2026-09-28, 추가 결정 5)의 시스템 탭 바는 덮지 않으므로
            //   덮이던 몫만 뺀다(TabBarBottomClearance) — 경고 카드와 바 사이의 보이는 간격은 기존과 같게 남는다.
            .padding(.bottom, TabBarBottomClearance.bottomPadding(legacy: DiveSpacing.xxl, systemTabBar: UIRenewal.usesSystemTabBar))
        }
        .navigationTitle("planner.title".localized)
        .navigationBarTitleDisplayMode(.large)  // v1.2 P0: 전 탭 라지 타이틀 통일
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        // v1.1.7 (오너 요청): 슬라이더 조정 중 계획이 한계를 '넘어가는 순간' 경고 햅틱 1회 —
        //   safe→error 전이에서만 발화(연속 진동 방지). 색 전환은 아래 슬라이더/값 tint가 담당.
        .sensoryFeedback(.warning, trigger: planHasError) { oldValue, newValue in
            !oldValue && newValue
        }
        // v2.1 (2026-09-22, 전체 점검): 단위를 바꾸면 두 수심을 새 단위의 정수 격자로 옮긴다.
        //   플래너 탭은 TabView 안에 있어 @State가 살아남는다. 종전에는 저장된 미터값이 그대로 남아,
        //   화면은 반올림한 숫자(14 m → "46 ft")를 보여주면서 RDP 조회는 옛 값(14 m 열, NDL 98)으로 했다 —
        //   같은 46 ft를 슬라이더로 고르면 16 m 열, NDL 72. 표시된 수심보다 긴 한계가 나왔다.
        //   피트 → 미터는 반대로 60 ft가 "18 m"로 보이며 20 m 열을 썼다. 격자로 옮길 때는 올림 —
        //   RDP 조회가 '같거나 다음 큰 열'이라, 입력보다 얕아지면 NDL이 늘어난다.
        .onChange(of: viewModel.settings.depthUnit) { _, newUnit in
            plannedDepth = PlannerDepthGrid.snappedMeters(plannedDepth, to: newUnit)
            previousDepth = PlannerDepthGrid.snappedMeters(previousDepth, to: newUnit)
        }
    }

    // MARK: - Parameters Card

    private var parametersCard: some View {
        VStack(spacing: DiveSpacing.xl) {
            VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                HStack {
                    Text("planner.target_depth".localized)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)

                    Spacer()

                    HStack(alignment: .lastTextBaseline, spacing: DiveSpacing.xxs) {
                        // v5 r (2026-05-29): 내부 계산은 미터(deco 정확) 유지, 표시만 단위 변환
                        Text("\(Int(UnitConversion.depthValue(plannedDepth, unit: viewModel.settings.depthUnit).rounded()))")
                            .font(DiveTypography.Phone.metricNumber)
                            .foregroundColor(depthAlert ? DiveColors.statRose : DiveColors.iphoneLabelPrimary)
                            .monospacedDigit()
                            .minimumScaleFactor(0.7)
                            .lineLimit(1)
                            .contentTransition(.numericText())
                            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: plannedDepth)
                        Text(viewModel.settings.depthUnit.symbol)
                            .font(DiveTypography.Phone.unitText)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                    }
                }

                // v1.1.7 (오너 요청): 수심이 한계(MOD/RDP 표 범위)를 벗어나면 슬라이더·값을 빨간색으로.
                // v1.1.7 (감사): 표의 42m(비상 전용) 열이 도달 가능하도록 상한 42 — 41~42m는 빨간 오류로 안내.
                // v2.0 (2026-09, 전체 감사): 슬라이더가 **표시 단위**로 움직인다.
                //   종전에는 저장 단위(m)에서 step 1이라, 피트 사용자는 값이 16.4 → 19.7 → 23.0 ft처럼
                //   뛰어 60/100/130 ft 같은 기본 계획 수심에 **도달할 수 없었다**.
                //   CLAUDE.md 규약: "스테퍼가 미터 저장에 묶여 있으면 step을 표시 단위에서 정해야 한다."
                //   범위 상한은 137 ft(41.76 m) — 138 ft는 42 m를 넘어 RDP 표 밖(tableDepth = nil)이 된다.
                //   하한 17 ft(5.18 m)는 기존 5 m 하한 이상이면서 정수 피트에 착지하는 첫 값이다.
                ThinSlider(value: plannedDepthInDisplayUnit,
                           range: viewModel.settings.depthUnit == .feet ? 17...137 : 5...42,
                           step: 1,
                           tint: depthAlert ? DiveColors.statRose : DiveColors.depthAdaptive,
                           a11yLabel: "planner.target_depth".localized,
                           a11yValue: UnitConversion.formatDepth(plannedDepth, unit: viewModel.settings.depthUnit, fractionDigits: 0))

                // RDP 조회 열 안내 — 올림(19m → 20m) 또는 EAD(나이트록스) 적용 시 사용자가 '왜 이 값인지' 알 수 있게.
                if let note = rdpDepthNote(actualDepth: plannedDepth, eadDepth: plannedEADDepth, tableDepth: rdp.tableDepth) {
                    Text(note)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                HStack {
                    Text("planner.bottom_time".localized)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)

                    Spacer()

                    HStack(alignment: .lastTextBaseline, spacing: DiveSpacing.xxs) {
                        Text(String(format: "%.0f", plannedTime))
                            .font(DiveTypography.Phone.metricNumber)
                            .foregroundColor(timeAlert ? DiveColors.statRose : DiveColors.iphoneLabelPrimary)
                            .monospacedDigit()
                            .minimumScaleFactor(0.7)
                            .lineLimit(1)
                            .contentTransition(.numericText())
                            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: plannedTime)
                        Text("unit.min".localized)
                            .font(DiveTypography.Phone.unitText)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                    }
                }

                // v1.1.7: RDP는 1분 단위 조회(10m 열은 219분까지) — 5분 스텝/60분 상한을 1분 스텝/120분으로 확장.
                // v1.1.7 (오너 요청): 무감압 한계(조정 NDL 포함) 초과 구간에서는 슬라이더·값을 빨간색으로.
                ThinSlider(value: $plannedTime, range: 5...120, step: 1,
                           tint: timeAlert ? DiveColors.statRose : DiveColors.depthAdaptive,
                           a11yLabel: "planner.bottom_time".localized,
                           a11yValue: "\(Int(plannedTime)) \("unit.min".localized)")
            }
        }
        .premiumCard(.medium)
    }

    // MARK: - Gas Selection Card

    private var gasSelectionCard: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.lg) {
            Text("planner.breathing_gas".localized)
                .font(DiveTypography.Phone.sectionTitle)
                .foregroundColor(DiveColors.iphoneLabelPrimary)

            HStack(spacing: DiveSpacing.md) {
                ForEach(GasType.allCases) { gas in
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                            selectedGas = gas
                        }
                    } label: {
                        Text(gas.displayName)
                            .font(DiveTypography.Phone.body)
                            .foregroundColor(selectedGas == gas ? .white : DiveColors.iphoneLabelSecondary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(
                                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                                    // v1.2 (2026-06 UX): 선택 배경 라이트만 depth(흰 글자 1.53:1) → #0E6B85(6.06:1) — 다크는 depth 그대로(다크 모드 변경 금지)
                                    .fill(selectedGas == gas ? DiveColors.depthProminent : DiveColors.iphoneCard)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                                    .stroke(selectedGas == gas ? Color.clear : DiveColors.iphoneCardBorder, lineWidth: 1)
                            )
                    }
                    .pressAnimation()
                    // v2.1 (2026-09-22, 전체 점검): 선택은 채움색으로만 드러나 VoiceOver에는 두 버튼이 똑같이
                    //   읽혔다 — NDL·MOD·EAD가 어느 가스 기준인지 알 수 없었다. 앱의 다른 선택 컨트롤과 같은 트레잇.
                    .accessibilityAddTraits(selectedGas == gas ? .isSelected : [])
                }
            }

            if selectedGas == .nitrox {
                VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                    Text("planner.oxygen_ratio".localized)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)

                    HStack {
                        Text("EAN\(customO2)")
                            .font(DiveTypography.Phone.statValue)
                            .foregroundColor(DiveColors.iphoneLabelPrimary)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: customO2)

                        Spacer()

                        Stepper("", value: $customO2, in: 21...40)
                            .labelsHidden()
                            .accessibilityLabel(Text("planner.oxygen_ratio".localized))
                    }

                    // v2.1 (2026-09-22, 전체 점검): 한계는 내림해서 적는다(PlannerMODLimit). 반올림하면
                    //   EAN28 @1.4의 39.99999999999999 m가 "40.0 m"로 보이는데 40 m 계획은 MOD 초과 오류가 났고,
                    //   피트에서는 EAN32 110.7 ft가 "111 ft"로 올라가 111 ft가 오류였다.
                    Text("\("planner.mod".localized): \(UnitConversion.formatDepth(PlannerMODLimit.limitMeters(modMeters: maxOperatingDepth, unit: viewModel.settings.depthUnit), unit: viewModel.settings.depthUnit))")
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)

                    // v1.1.7: 나이트록스는 EAD로 공기 RDP 조회 — 방식 명시(별도 EANx 표 아님)
                    Text("planner.nitrox_ead_note".localized)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .premiumCard(.medium)
    }

    // MARK: - Repetitive Dive Card (RDP Table 2/3)

    private var repetitiveCard: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.lg) {
            Toggle(isOn: $isRepetitive) {
                VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                    Text("planner.repetitive_dive".localized)
                        .font(DiveTypography.Phone.sectionTitle)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                    Text("planner.repetitive_desc".localized)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(DiveColors.depthAdaptive)

            if isRepetitive {
                Divider()

                plannerSliderRow(title: "planner.previous_depth".localized,
                                 valueText: "\(Int(UnitConversion.depthValue(previousDepth, unit: viewModel.settings.depthUnit).rounded()))",
                                 unit: viewModel.settings.depthUnit.symbol,
                                 value: previousDepthInDisplayUnit,
                                 range: viewModel.settings.depthUnit == .feet ? 17...137 : 5...42,
                                 step: 1)

                plannerSliderRow(title: "planner.previous_time".localized,
                                 valueText: String(format: "%.0f", previousTime),
                                 unit: "unit.min".localized,
                                 value: $previousTime, range: 5...120, step: 1,
                                 alert: rdp.previousDiveExceedsNDL || (rdp.treatedAsContinuousDive && rdp.overrunMinutes > 0))

                plannerSliderRow(title: "planner.surface_interval".localized,
                                 valueText: surfaceIntervalText,
                                 unit: "",
                                 value: $surfaceIntervalMinutes, range: 0...360, step: 5)

                Divider()

                // RDP 단계별 결과 — 1차 종료 그룹 → 휴식 후 그룹 → RNT → 조정 NDL
                VStack(spacing: 0) {
                    if rdp.previousDiveExceedsNDL {
                        WarningRow(text: "planner.warn_prev_exceeds_ndl".localized, severity: .error)
                            .padding(.vertical, DiveSpacing.sm)
                    } else if rdp.treatedAsContinuousDive {
                        // RDP: 표층 휴식 10분 미만 → 하나의 연속 다이빙(바텀 타임 합산·더 깊은 수심)
                        WarningRow(text: "planner.continuous_dive".localized, severity: .warning)
                            .padding(.vertical, DiveSpacing.sm)
                        Divider()
                        repetitiveRow(label: "planner.adjusted_ndl".localized,
                                      value: rdp.allowedBottomTime.map { "\($0) \("unit.min".localized)" } ?? "—",
                                      emphasized: true)
                    } else {
                        repetitiveRow(label: "planner.group_after_dive1".localized,
                                      value: rdp.previousEndGroup.map(String.init) ?? "—")
                        Divider()
                        if rdp.noResidualAfterInterval {
                            repetitiveRow(label: "planner.group_after_si".localized, value: "—")
                            Text("planner.no_residual".localized)
                                .font(DiveTypography.Phone.caption)
                                .foregroundColor(DiveColors.iphoneLabelSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, DiveSpacing.sm)
                        } else {
                            repetitiveRow(label: "planner.group_after_si".localized,
                                          value: rdp.groupAfterInterval.map(String.init) ?? "—")
                            Divider()
                            repetitiveRow(label: "planner.rnt".localized,
                                          value: rdp.residualNitrogenTime.map { "\($0) \("unit.min".localized)" } ?? "—")
                            Divider()
                            repetitiveRow(label: "planner.adjusted_ndl".localized,
                                          value: rdp.allowedBottomTime.map { "\($0) \("unit.min".localized)" } ?? "—",
                                          emphasized: true)
                        }
                    }
                }
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: isRepetitive)
        .premiumCard(.medium)
    }

    private func plannerSliderRow(title: String, valueText: String, unit: String,
                                  value: Binding<Double>, range: ClosedRange<Double>, step: Double,
                                  alert: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            HStack {
                Text(title)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                Spacer()
                HStack(alignment: .lastTextBaseline, spacing: DiveSpacing.xxs) {
                    Text(valueText)
                        .font(DiveTypography.Phone.statValue)
                        .foregroundColor(alert ? DiveColors.statRose : DiveColors.iphoneLabelPrimary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .contentTransition(.numericText())
                        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: value.wrappedValue)
                    if !unit.isEmpty {
                        Text(unit)
                            .font(DiveTypography.Phone.unitText)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                    }
                }
            }
            ThinSlider(value: value, range: range, step: step,
                       tint: alert ? DiveColors.statRose : DiveColors.depthAdaptive,
                       a11yLabel: title, a11yValue: valueText + (unit.isEmpty ? "" : " " + unit))
        }
    }

    private func repetitiveRow(label: String, value: String, emphasized: Bool = false) -> some View {
        HStack {
            Text(label)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelPrimary)
            Spacer()
            Text(value)
                .font(DiveTypography.Phone.statValue)
                .foregroundColor(emphasized ? DiveColors.iphoneLabelPrimary : DiveColors.iphoneLabelSecondary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.vertical, DiveSpacing.sm)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(label): \(value)"))
    }

    /// 표층 휴식은 **설정값**이지 경과 계기가 아니다.
    ///
    /// v2.0.1 (감사 3라운드): 종전에는 `1:00` 같은 시계 표기였는데, 바로 위 '이전 다이빙 시간' 행은
    ///   `40 min`으로 단위를 달고 있어 같은 카드 안에서 읽는 법이 갈렸다(1:00이 1분인지 1시간인지
    ///   행마다 다르게 읽힌다). 시계형 m:ss는 경과 시간 계기에만 쓰고 설정값에는 단위를 붙인다.
    ///   단위 키는 이미 있는 것을 쓴다 — unit.hour_short / unit.min(앱의 다른 세 곳과 같은 관례).
    ///   plannerSliderRow가 a11yValue를 valueText에서 만들므로 VoiceOver도 같이 고쳐진다.
    private var surfaceIntervalText: String {
        let total = Int(surfaceIntervalMinutes)
        let hours = total / 60
        let minutes = total % 60
        let minuteUnit = "unit.min".localized
        guard hours > 0 else { return "\(minutes) \(minuteUnit)" }
        let hourUnit = "unit.hour_short".localized
        return minutes == 0 ? "\(hours) \(hourUnit)"
                            : "\(hours) \(hourUnit) \(minutes) \(minuteUnit)"
    }

    // MARK: - Calculation Results

    private var calculationResults: some View {
        // v1.1.4 (2026-07 프리미엄 리디자인): 결과를 Hero 카드로 승격 — NDL 대형 숫자(안전/부족 의미색) +
        //   Gas·SAC 서브지표를 히어로 표면(밝은 레이어)에. 세부(평균 수심/필요 공기)는 아래 grouped 카드.
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            HStack {
                Text("planner.results".localized)
                    .font(DiveTypography.Phone.sectionTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                Spacer()
                Text("planner.reference_only".localized)
                    .font(DiveTypography.Phone.microLabel)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
            }

            heroResultCard

            // 세부 결과 (압력 그룹 / 총 바텀 타임 / 평균 수심 / 필요 공기) — borderless 행 grouped 카드
            VStack(spacing: 0) {
                ResultCard(
                    title: "planner.pressure_group".localized,
                    value: rdp.endGroup.map(String.init) ?? "—",
                    icon: "tag.fill",   // v1.1.7: textformat.abc는 로케일별 글리프(ko: '가나다')라 중립 아이콘 사용
                    statusColor: rdp.endGroup == nil && rdp.isEvaluable ? DiveColors.statRose : nil
                )
                if isRepetitive, rdp.residualNitrogenTime != nil {
                    Divider().padding(.leading, DiveSpacing.lg + ResultCard.iconColumn + DiveSpacing.md)
                    ResultCard(
                        title: "planner.total_bottom_time".localized,
                        value: "\(rdp.totalBottomTime) \("unit.min".localized)",
                        icon: "sum"
                    )
                }
                Divider().padding(.leading, DiveSpacing.lg + ResultCard.iconColumn + DiveSpacing.md)
                ResultCard(
                    title: "planner.avg_depth".localized,
                    value: UnitConversion.formatDepth(averageDepth, unit: viewModel.settings.depthUnit),
                    icon: "chart.line.downtrend.xyaxis"
                )
                Divider().padding(.leading, DiveSpacing.lg + ResultCard.iconColumn + DiveSpacing.md)
                ResultCard(
                    title: "planner.required_air".localized,
                    value: String(format: "%.0f L", requiredAir),
                    icon: "wind"
                )
            }
            .background(DiveColors.iphoneCard)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                    .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
            )

            // v1.1.7: 계산 근거 — PADI RDP(미터법) 표. 고도는 RDP 적용 범위(해수면~300m) 밖.
            Text("planner.rdp_basis".localized)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Hero 결과 카드 — NDL 대형 + Gas/SAC 서브지표.
    private var heroResultCard: some View {
        // v1.1.7 (감사): MOD 초과·최소 표층 휴식 위반도 '오류'인데 NDL만 보고 emerald로 표시되던 문제 —
        //   경고 카드와 같은 판정(planHasError)을 색의 단일 소스로 사용.
        let ndlOK = !planHasError
        let ndlColor = ndlOK ? DiveColors.statEmerald : DiveColors.statRose
        let gasValue = selectedGas == .nitrox ? "EAN\(customO2)" : "gas.air".localized
        let ndlText: String = rdp.allowedBottomTime.map { String($0) } ?? "—"
        return VStack(alignment: .leading, spacing: DiveSpacing.lg) {
            // NDL 대형
            VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                HStack(spacing: DiveSpacing.xs) {
                    Image(systemName: "clock.fill")
                        .font(.subheadline)
                        .foregroundColor(ndlColor)
                    Text(isRepetitive && (rdp.residualNitrogenTime != nil || rdp.treatedAsContinuousDive)
                         ? "planner.adjusted_ndl".localized
                         : "planner.ndl".localized)
                        .font(DiveTypography.Phone.label)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                    Spacer()
                    Text("PADI RDP")
                        .font(DiveTypography.Phone.microLabel)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                }
                MetricValue(
                    value: ndlText,
                    unit: rdp.allowedBottomTime == nil ? "" : "unit.min".localized,
                    valueFont: DiveTypography.Phone.heroNumber,
                    unitFont: DiveTypography.Phone.unitLarge,
                    valueColor: ndlColor
                )
                .contentTransition(.numericText())
                .animation(.spring(response: 0.3, dampingFraction: 0.8), value: rdp.allowedBottomTime)
                // NDL 부족/계획 불가 시에만 경고 캡션 — 충분하면 emerald 색이 상태를 전달(절제)
                if !ndlOK {
                    Text(heroProblemText)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(ndlColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider().overlay(DiveColors.iphoneCardBorder)

            // Gas / SAC 서브지표
            HStack(spacing: 0) {
                heroSubMetric(icon: "aqi.medium", label: "planner.breathing_gas".localized, value: gasValue)
                Rectangle()
                    .fill(DiveColors.iphoneCardBorder)
                    .frame(width: 1, height: DiveSpacing.xxxl)
                heroSubMetric(icon: "lungs.fill", label: "planner.est_sac".localized,
                              value: String(format: "%.0f L/%@", estimatedSAC, "unit.min".localized))
            }
        }
        .premiumCard(.hero)
    }

    /// 히어로 카드 하단 문제 요약 — 경고 카드의 상세와 같은 판정 소스(rdp/planHasError)
    private var heroProblemText: String {
        if rdp.tableDepth == nil { return "planner.warn_depth_beyond_rdp".localized }
        if rdp.previousDiveExceedsNDL { return "planner.warn_prev_exceeds_ndl".localized }
        if rdp.repetitiveNotPermitted {
            return rdp.repetitiveDepthBeyondTable
                ? "planner.warn_repetitive_depth_limit".localized
                : "planner.warn_repetitive_not_permitted".localized
        }
        if rdp.exceedsNDL { return "planner.warn_ndl_exceeded".localized }
        if modExceeded {
            return "planner.warn_mod_exceeded".localized
        }
        // v2.0 (감사): 네 번째 사용처 — 여기도 실제 계획 수심 기준이어야 헤더 문구가 오류 상태와 일치한다.
        if plannedDepthIsEmergencyOnly { return "planner.warn_42m_emergency".localized }
        return "planner.warn_ndl_exceeded".localized
    }

    private func heroSubMetric(icon: String, label: String, value: String) -> some View {
        VStack(spacing: DiveSpacing.xs) {
            HStack(spacing: DiveSpacing.xs) {
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                Text(label)
                    .font(DiveTypography.Phone.microLabel)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(DiveTypography.Phone.secondaryValue)
                .foregroundColor(DiveColors.iphoneLabelPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(label): \(value)"))
    }

    // MARK: - Profile Chart

    private var profileChart: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            Text("planner.dive_profile".localized)
                .font(DiveTypography.Phone.sectionTitle)
                .foregroundColor(DiveColors.iphoneLabelPrimary)

            Chart {
                ForEach(descentProfile, id: \.time) { point in
                    LineMark(
                        x: .value("planner.chart_time".localized, point.time),
                        y: .value("planner.chart_depth".localized, point.depth)
                    )
                    .foregroundStyle(DiveColors.depthAdaptive)
                    .interpolationMethod(.catmullRom)

                    AreaMark(
                        x: .value("planner.chart_time".localized, point.time),
                        y: .value("planner.chart_depth".localized, point.depth)
                    )
                    .foregroundStyle(DiveColors.depthAdaptive.opacity(0.15))
                    .interpolationMethod(.catmullRom)
                }

                ForEach(bottomProfile, id: \.time) { point in
                    LineMark(
                        x: .value("planner.chart_time".localized, point.time),
                        y: .value("planner.chart_depth".localized, point.depth)
                    )
                    .foregroundStyle(DiveColors.depthAdaptive)

                    AreaMark(
                        x: .value("planner.chart_time".localized, point.time),
                        y: .value("planner.chart_depth".localized, point.depth)
                    )
                    .foregroundStyle(DiveColors.depthAdaptive.opacity(0.15))
                }

                ForEach(ascentProfile, id: \.time) { point in
                    LineMark(
                        x: .value("planner.chart_time".localized, point.time),
                        y: .value("planner.chart_depth".localized, point.depth)
                    )
                    .foregroundStyle(DiveColors.depthAdaptive)
                    .interpolationMethod(.catmullRom)

                    AreaMark(
                        x: .value("planner.chart_time".localized, point.time),
                        y: .value("planner.chart_depth".localized, point.depth)
                    )
                    .foregroundStyle(DiveColors.depthAdaptive.opacity(0.15))
                    .interpolationMethod(.catmullRom)
                }
            }
            .frame(height: 200)
            .chartYScale(domain: .automatic(includesZero: true, reversed: true))
            // v2.1 (2026-09-22, 전체 점검): 데이터는 미터라 자동 눈금은 둥근 **미터**(0/5/10/15/20)에 서고
            //   라벨만 변환돼 피트 화면이 0/16/33/49/66 ft로 읽혔다. 피트면 둥근 피트 눈금을 미터로 바꿔 넘긴다.
            .chartYAxis {
                if let ticks = PlannerDepthAxis.tickMeters(maxDepthMeters: plannedDepth,
                                                           unit: viewModel.settings.depthUnit) {
                    AxisMarks(position: .leading, values: ticks) { value in
                        AxisValueLabel { depthAxisLabel(value) }
                    }
                } else {
                    AxisMarks(position: .leading) { value in
                        AxisValueLabel { depthAxisLabel(value) }
                    }
                }
            }
            .chartXAxis {
                AxisMarks { value in
                    AxisValueLabel {
                        if let time = value.as(Double.self) {
                            Text("\(Int(time))'")
                                .foregroundColor(DiveColors.iphoneLabelSecondary)
                                .font(DiveTypography.Phone.caption)
                        }
                    }
                }
            }
            // P2 VoiceOver: 계획 프로필 차트는 스크린리더에 무음 → 계획 수심/바텀 타임 요약 제공
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("a11y.planner_profile_chart".localized))
            .accessibilityValue(Text(String(format: "a11y.planner_profile_value".localized,
                UnitConversion.formatDepth(plannedDepth, unit: viewModel.settings.depthUnit),
                Int(plannedTime))))
        }
        .premiumCard(.medium)
    }

    @ViewBuilder
    private func depthAxisLabel(_ value: AxisValue) -> some View {
        if let depth = value.as(Double.self) {
            Text(UnitConversion.formatDepth(depth, unit: viewModel.settings.depthUnit, fractionDigits: 0))
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .font(DiveTypography.Phone.caption)
        }
    }

    // MARK: - Warnings Card

    private var warningsCard: some View {
        // v1.2 (2026-07 craft): 정보 baseline은 중립 프레임. 실제 위험 행이 있을 때만 amber(warning)/rose(error)로 승격 —
        //   안전한 계획이 상시 경보처럼 보이지 않게 한다.
        // v2.1 (2026-09-22, 전체 점검): 판정을 PlannerWarningsHeader로 옮기고 연속 다이빙 경고를 포함했다 —
        //   그 행은 amber 삼각형(.warning)으로 그려지는데 헤더만 회색 info로 남아 '문제 없음'처럼 읽혔다.
        let headerLevel = PlannerWarningsHeader.level(planHasError: planHasError,
                                                      tankInsufficient: tankInsufficient,
                                                      rdp: rdp)
        let hasError = headerLevel == .error
        let hasWarning = headerLevel == .warning
        let accent: Color? = hasError ? DiveColors.statRose : (hasWarning ? DiveColors.ndlWarning : nil)
        let headerIcon = hasError ? "xmark.circle.fill" : (hasWarning ? "exclamationmark.triangle.fill" : "info.circle.fill")
        return VStack(alignment: .leading, spacing: DiveSpacing.md) {
            Label("planner.warnings".localized, systemImage: headerIcon)
                .font(DiveTypography.Phone.sectionTitle)
                .foregroundColor(accent ?? DiveColors.iphoneLabelSecondary)

            // ── 오류 (계획 불가 / 한계 초과) ──
            if rdp.tableDepth == nil {
                WarningRow(text: "planner.warn_depth_beyond_rdp".localized, severity: .error)
            }
            if rdp.previousDiveExceedsNDL {
                WarningRow(text: "planner.warn_prev_exceeds_ndl".localized, severity: .error)
            }
            if rdp.repetitiveNotPermitted {
                WarningRow(text: rdp.repetitiveDepthBeyondTable
                           ? "planner.warn_repetitive_depth_limit".localized
                           : "planner.warn_repetitive_not_permitted".localized,
                           severity: .error)
            }
            if rdp.exceedsNDL {
                WarningRow(text: "planner.warn_ndl_exceeded".localized, severity: .error)
                // RDP 비상 감압 규칙 — 계획 단계에서 '초과하면 이렇게 된다'를 알려 NDL 초과 계획을 막는다.
                // v1.1.7 (2차 감사): 비상 감압 정지 수심도 사용자 단위로 — 다이버가 실제로 수행하는 값.
                WarningRow(text: String(format: rdp.overrunMinutes <= RDPTable.emergencyDecoShortOverrunMinutes
                                        ? "planner.emergency_deco_short".localized
                                        : "planner.emergency_deco_long".localized,
                                        UnitConversion.formatDepth(5, unit: viewModel.settings.depthUnit, fractionDigits: 0)),
                           severity: .error)
            }
            if let minSI = rdp.minimumSurfaceIntervalViolation {
                // v1.1.7 (감사): 오류 → 주의 강등 (RDP 원문: 3회 이상 계획 시 규칙)
                WarningRow(text: minSI >= RDPTable.minSurfaceIntervalYZ
                           ? "planner.warn_min_si_yz".localized
                           : "planner.warn_min_si_wx".localized,
                           severity: .warning)
            }
            if modExceeded {
                WarningRow(text: "planner.warn_mod_exceeded".localized, severity: .error)
            }
            // v2.0 (감사): EAD 환산 열이 아니라 **실제 계획 수심** 기준(plannedDepthIsEmergencyOnly).
            if plannedDepthIsEmergencyOnly {
                WarningRow(text: "planner.warn_42m_emergency".localized, severity: .error)
            }

            // ── 주의 ──
            if rdp.treatedAsContinuousDive {
                WarningRow(text: "planner.continuous_dive".localized, severity: .warning)
            }
            // v1.1.7 (2차 감사): 안전 정지 수심을 사용자 단위로 — 피트 사용자 화면에 "5m"가 섞여 나오던 문제.
            //   (RDP 표 범위 문구의 40/42m은 표 자체 속성이라 미터 유지)
            let stopDepthText = UnitConversion.formatDepth(5, unit: viewModel.settings.depthUnit, fractionDigits: 0)
            let deepThresholdText = UnitConversion.formatDepth(Double(RDPTable.safetyStopRequiredDepth),
                                                               unit: viewModel.settings.depthUnit, fractionDigits: 0)
            if rdp.safetyStopRequired && rdp.tableDepth != nil {
                WarningRow(text: String(format: "planner.safety_stop_required".localized,
                                        stopDepthText, deepThresholdText), severity: .warning)
            } else {
                WarningRow(text: String(format: "planner.info_safety_stop".localized, stopDepthText), severity: .info)
            }
            if tankInsufficient {
                WarningRow(text: "planner.warn_tank_insufficient".localized, severity: .warning)
            }

            // ── 정보 ──
            // v1.1.7 (2차 감사): 상승 속도(18m/분 = 60ft/분)와 추가 계획 수심(4m = 13ft)도 사용자 단위로.
            WarningRow(text: String(format: "planner.info_rdp_rules".localized,
                                    rdpAscentRateText,
                                    UnitConversion.formatDepth(4, unit: viewModel.settings.depthUnit, fractionDigits: 0)),
                       severity: .info)
            WarningRow(text: "planner.info_use_computer".localized, severity: .info)
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                .fill(accent?.opacity(0.08) ?? DiveColors.iphoneCard)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                .stroke(accent?.opacity(0.2) ?? DiveColors.iphoneCardBorder, lineWidth: 1)
        )
    }

    // MARK: - Dive Brief (Phase 5 — flag 뒤, 표시 전용 v1)

    @ObservedObject private var briefConnectivity = WatchConnectivityManager.shared
    @State private var lastSentBriefID: UUID? = nil
    @State private var briefSendResult: WatchConnectivityManager.DiveBriefSendResult? = nil
    @State private var showBriefGasConfirm = false

    /// P1-5: NDL 초과·MOD 초과(에러 계획)는 전송 차단 — 위험 계획을 워치 브리핑으로 배포하지 않는다.
    /// v1.1.7: RDP 판정(표 밖·반복 불가·최소 휴식 위반 포함)으로 일원화.
    private var briefBlockedByError: Bool { planHasError }

    /// P1-5: 가스 부족 warning 계획은 명시 확인 후에만 전송.
    private var briefHasGasWarning: Bool { tankInsufficient }

    private func performBriefSend() {
        let brief = currentBrief
        lastSentBriefID = brief.briefID
        briefSendResult = briefConnectivity.sendDiveBrief(brief)
    }

    /// 현재 플랜 입력 + 설정 스냅샷으로 브리프 생성 — 진행 중 다이빙 반영 없음(시작 전 스냅샷 원칙).
    private var currentBrief: DiveBrief {
        DiveBrief(
            briefID: UUID(),
            targetDepth: plannedDepth,
            bottomTimeMin: Int(plannedTime),
            gasO2Percent: selectedGas == .air ? 21 : customO2,
            gfLow: Int((viewModel.settings.conservativeLevel.gfLow * 100).rounded()),
            gfHigh: Int((viewModel.settings.conservativeLevel.gfHigh * 100).rounded()),
            site: nil,
            createdAt: Date()
        )
    }

    private var briefStatusText: String {
        guard let sent = lastSentBriefID else { return "" }
        // P1-5: pairing/설치/세션 실패는 failed로 — queued로 오표시하지 않는다.
        if briefSendResult == .failed { return "plan.brief.failed".localized }
        if briefConnectivity.lastDiveBriefAckID == sent {
            return "plan.brief.acked".localized
        }
        return briefSendResult == .sentLive ? "plan.brief.sent".localized
                                            : "plan.brief.queued".localized
    }

    private var diveBriefCard: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            SectionHeader(icon: "applewatch.radiowaves.left.and.right", title: "plan.brief.title".localized)

            Text("plan.brief.desc".localized)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                // P1-5: 가스 부족 warning은 명시 확인 후에만 전송.
                if briefHasGasWarning {
                    showBriefGasConfirm = true
                } else {
                    performBriefSend()
                }
            } label: {
                HStack(spacing: DiveSpacing.sm) {
                    Image(systemName: "arrow.up.forward.app")
                    Text("plan.brief.send".localized)
                        .font(DiveTypography.Phone.label)
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                    .fill(briefBlockedByError ? DiveColors.iphoneMuted : DiveColors.accentProminent))
            }
            .buttonStyle(.plain)
            .disabled(briefBlockedByError)   // P1-5: NDL/MOD 에러 계획 전송 차단

            if briefBlockedByError {
                HStack(spacing: DiveSpacing.xs) {
                    Image(systemName: "xmark.octagon.fill")
                        .font(DiveTypography.Phone.caption)
                    Text("plan.brief.blocked".localized)
                        .font(DiveTypography.Phone.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundColor(DiveColors.statRose)
            }

            if !briefStatusText.isEmpty {
                HStack(spacing: DiveSpacing.xs) {
                    Image(systemName: briefSendResult == .failed ? "exclamationmark.triangle.fill"
                          : (briefConnectivity.lastDiveBriefAckID == lastSentBriefID
                             ? "checkmark.circle.fill" : "clock"))
                        .font(DiveTypography.Phone.caption)
                    Text(briefStatusText)
                        .font(DiveTypography.Phone.caption)
                }
                .foregroundColor(briefSendResult == .failed ? DiveColors.statRose
                                 : (briefConnectivity.lastDiveBriefAckID == lastSentBriefID
                                    ? DiveColors.statEmerald : DiveColors.iphoneLabelSecondary))
            }
        }
        .premiumCard(.medium)
        .confirmationDialog("plan.brief.gas_confirm".localized,
                            isPresented: $showBriefGasConfirm, titleVisibility: .visible) {
            Button("plan.brief.gas_confirm_send".localized, role: .destructive) {
                performBriefSend()
            }
            Button("general.close".localized, role: .cancel) { }
        }
    }

    // MARK: - Calculations (PADI RDP)

    private var planFO2: Double {
        selectedGas == .nitrox ? Double(customO2) / 100.0 : 0.21
    }

    /// 계획 수심의 RDP 조회 수심 — 공기면 그대로, 나이트록스면 EAD.
    private var plannedEADDepth: Double {
        selectedGas == .nitrox ? RDPTable.equivalentAirDepth(depthMeters: plannedDepth, fO2: planFO2) : plannedDepth
    }

    /// 이전 다이빙의 RDP 조회 수심 — 같은 가스 가정(플래너 단순화, 카드 설명에 명시).
    private var previousEADDepth: Double {
        selectedGas == .nitrox ? RDPTable.equivalentAirDepth(depthMeters: previousDepth, fO2: planFO2) : previousDepth
    }

    /// RDP 평가 결과 — 모든 NDL/그룹/경고의 단일 소스.
    private var rdp: RDPTable.PlanResult {
        let prev: RDPTable.PreviousDive? = isRepetitive
            ? RDPTable.PreviousDive(depthMeters: previousEADDepth,
                                    bottomTimeMinutes: Int(previousTime),
                                    surfaceIntervalMinutes: Int(surfaceIntervalMinutes))
            : nil
        return RDPTable.evaluate(depthMeters: plannedEADDepth, bottomTimeMinutes: Int(plannedTime), previous: prev)
    }

    /// 수심 자체가 문제인 상태 — RDP 표 범위(42m) 밖, 나이트록스 MOD 초과, 42m 비상 전용, 반복 40m 초과.
    /// 실제 계획 수심이 RDP 42 m(비상 전용) 열에 해당하는가.
    ///
    /// v2.0 (2026-09, 전체 감사): 종전에는 세 곳 모두 `rdp.tableDepth`(= **EAD로 환산한 조회 열**)를
    ///   검사했다. 나이트록스는 EAD가 항상 실제 수심보다 얕으므로 41~42 m 계획이 40 m 열로 내려가,
    ///   MOD가 그보다 깊은 혼합기에서는 42 m 비상전용 경고·depthAlert·planHasError가 **전부 사라졌다**.
    ///   실측: EAN26 42 m → EAD 38.71 m → 열 40 (MOD 43.85 m라 MOD 오류도 없음) → 슬라이더는 파란색,
    ///   히어로는 초록으로 'NDL 9분'을 표시하고 경고 햅틱도 울리지 않는다.
    ///   (같은 현상: 41 m에서 EAN23~27, 42 m에서 EAN25~26 — 산식 전수 확인.)
    ///   비상전용/레크리에이션 한계는 질소 등가 수심이 아니라 **다이버가 실제로 내려가는 수심**의
    ///   문제다. 88번 줄 주석의 계약("41~42m는 빨간 오류로 안내")도 실제 수심을 말한다.
    ///   NDL 조회는 종전대로 EAD 열(rdp.tableDepth)을 쓴다 — 그쪽은 질소 부하가 맞다.
    private var plannedDepthIsEmergencyOnly: Bool {
        RDPTable.tableDepth(forDepthMeters: plannedDepth) == RDPTable.emergencyOnlyDepth
    }

    /// 수심 슬라이더·값의 빨간색 표시에 사용.
    private var depthAlert: Bool {
        rdp.tableDepth == nil
            || plannedDepthIsEmergencyOnly
            || rdp.repetitiveDepthBeyondTable
            || modExceeded
    }

    /// 나이트록스 계획 수심이 **화면에 적힌** MOD를 넘는가 — 네 판정 지점(오류 행·depthAlert·
    /// planHasError·히어로 문구)의 단일 소스.
    ///
    /// v2.1 (2026-09-22, 전체 점검): 종전 네 곳은 정확한 double(`plannedDepth > maxOperatingDepth`)과
    ///   비교했고 캡션은 반올림한 값을 적었다. IEEE에서 1.4/0.28 = 4.999999999999999라 EAN28 MOD는
    ///   39.99999999999999 m — 캡션 "40.0 m"인데 40 m 계획이 빨간 슬라이더·경고 햅틱·MOD 초과 오류를
    ///   냈다. 피트에서는 반대로 110.7 ft가 "111 ft"로 올라가 적힌 값을 그대로 옮긴 111 ft가 오류였다.
    ///   이제 캡션과 판정이 같은 내림 값을 쓴다(PlannerMODLimit).
    private var modExceeded: Bool {
        selectedGas == .nitrox
            && PlannerMODLimit.exceeds(depthMeters: plannedDepth, modMeters: maxOperatingDepth,
                                       unit: viewModel.settings.depthUnit)
    }

    /// 계획 시간이 문제인 상태 — 무감압 한계(반복이면 조정 NDL) 초과, 또는 허용치 산출 불가(반복 불가·이전 다이빙 초과).
    /// 바텀 타임 슬라이더·값의 빨간색 표시에 사용.
    private var timeAlert: Bool {
        rdp.exceedsNDL || (rdp.tableDepth != nil && rdp.allowedBottomTime == nil)
    }

    /// 계획이 '오류'(전송 차단·빨간 헤더) 상태인가 — 표 밖, 이전 다이빙 NDL 초과, 반복 불가, NDL 초과, 최소 휴식 위반, MOD 초과, 42m.
    private var planHasError: Bool {
        // v1.1.7 (감사): 최소 표층 휴식(W/X 1h·Y/Z 3h)은 RDP 원문상 '하루 3회 이상 계획 시' 규칙 —
        //   2회 계획만 모델링하는 플래너에서 합법적 계획을 오류로 차단하지 않도록 '주의'로 강등(경고 카드에 표시).
        !rdp.isEvaluable
            || rdp.exceedsNDL
            || modExceeded
            || plannedDepthIsEmergencyOnly
    }

    /// RDP 최대 상승 속도 표기 — 18 m/min(미터) / 60 ft/min(피트).
    /// v2.1 (2026-09-22, 전체 점검): 종전에는 `"18m/" + unit.min`을 이어 붙여 "18m/Min."(de) ·
    ///   "60ft/分钟"(zh) 같은 혼합 표기가 됐다. 이제 앱의 공용 속도 형식(formatAscentRate)과 같은
    ///   "값 기호/min" — 값만 RDP 인쇄값(피트 60, 변환값 59가 아님)을 유지한다.
    private var rdpAscentRateText: String {
        PlannerRDPText.ascentRate(unit: viewModel.settings.depthUnit)
    }

    /// 계획 소모량이 용량의 80 %를 넘는가 — 즉 **예비 20 %를 남기지 못하는가**.
    /// requiredAir가 평균 수심 적분값이 된 뒤로 이 비교가 곧 '출수 잔압 < 시작압의 20 %'다.
    private var tankInsufficient: Bool {
        requiredAir > Double(viewModel.tankConfig.volumeLiters) * Double(viewModel.tankConfig.startBar) * 0.8
    }

    /// RDP 조회 열 안내 문구 — 올림/EAD/연속 다이빙이 적용된 경우에만. 판정은 PlannerDepthNote.
    private func rdpDepthNote(actualDepth: Double, eadDepth: Double, tableDepth: Int?) -> String? {
        let unit = viewModel.settings.depthUnit
        let note = PlannerDepthNote.resolve(actualDepth: actualDepth, eadDepth: eadDepth,
                                            tableDepth: tableDepth, isNitrox: selectedGas == .nitrox,
                                            treatedAsContinuousDive: rdp.treatedAsContinuousDive, unit: unit)
        func columnText(_ td: Int) -> String {
            UnitConversion.formatDepth(Double(td), unit: unit, fractionDigits: 0)
        }
        switch note {
        case .none:
            return nil
        case .continuous(let td):
            return String(format: "planner.continuous_column_format".localized, columnText(td))
        case .ead(let ead, let td):
            // v1.1.7 (감사): EAD를 정수로 반올림하면(24.4 → 24) 24 → 25열 올림이 오표기처럼 보임 → 소수 1자리로 표시.
            let eadText = UnitConversion.formatDepth(ead, unit: unit, fractionDigits: 1)
            return String(format: "planner.ead_format".localized, eadText, columnText(td))
        case .roundedUp(let td):
            return String(format: "planner.rdp_depth_format".localized, columnText(td))
        }
    }

    private var maxOperatingDepth: Double {
        let fo2 = Double(customO2) / 100.0
        let ppo2Max = viewModel.settings.ppO2Dive
        return GasPhysics.maxOperatingDepth(fO2: fo2, ppO2Max: ppo2Max)
    }

    private var estimatedSAC: Double {
        // v1.1.7 (감사): SAC가 기록되지 않은 로그(프리다이브·트랜스미터 미사용 = avgSAC 0/미미)를 평균에서 제외 —
        //   0들이 평균을 희석해 필요 가스량이 과소 추정되고 탱크 경고가 눌리던 문제 수정.
        let validSACs = viewModel.logs.map(\.avgSAC).filter { $0 > 5.0 }
        guard !validSACs.isEmpty else { return 15.0 }
        return validSACs.reduce(0, +) / Double(validSACs.count)
    }

    /// 계획 가스 소모량(L) — 화면이 **그리는 프로파일의 시간가중 평균 수심**에서 적분한다.
    ///
    /// v2.0.1 (감사 3라운드): 종전에는 최대 계획 수심의 주변압에 다시 ×1.5 예비를 곱했다. 같은
    ///   화면이 스스로 '평균 수심 16.6 m'를 그려 놓고 가스량만 18 m 사각형으로 계산한 셈이라,
    ///   기본 화면(18 m/40분 · 12 L/200 bar)에서 2898 L이 나와 가용 80 %(1920 L)를 넘었다 —
    ///   47 bar를 남기고 나오는 교과서적 다이브에 '탱크 용량 부족'이 떴다. 표준 프로파일 × 탱크
    ///   36개 조합 중 30개에서 발화했다(수정 후 11개, 그 11개는 실제로 예비 20 %를 못 남긴다).
    ///   **예비는 한 번만 센다**: 임계가 용량의 80 %이므로 남는 20 %가 예비다. 그래서 이 값은
    ///   '예비 포함'이 아니라 계획 소모량이고, planner.required_air 라벨에서 괄호를 뺐다.
    private var requiredAir: Double {
        let sac = estimatedSAC
        let ambientPressure = (averageDepth / 10.0) + 1.0
        let totalTime = plannedTime + descentTime + ascentTime
        return sac * ambientPressure * totalTime
    }

    private var descentTime: Double {
        return plannedDepth / 18.0
    }

    private var ascentTime: Double {
        return (plannedDepth / 9.0) + 3.0
    }

    /// 화면에 그려지는 계획 프로파일(하강 → 바텀 → 상승 + 안전 정지)의 시간가중 평균 수심.
    ///
    /// v1.1.7 (출시 감사): 종전에는 `plannedDepth * 0.75`라는 근거 없는 계수였다. 플래너 자신은
    ///   사각 프로파일을 그리고 필요 공기도 **계획 수심**의 주변압으로 계산하는데, '평균 수심'만
    ///   계획 수심의 75%라고 적어 같은 화면의 두 값이 서로를 부정했다(30m·40분이면 실제
    ///   시간가중 평균은 약 27m인데 22.5m로 표시). 그리는 곡선에서 직접 사다리꼴 적분해
    ///   프로파일이 바뀌어도 표시가 따라가게 한다.
    private var averageDepth: Double {
        let points = descentProfile + bottomProfile + ascentProfile
        guard let first = points.first, let last = points.last, last.time > first.time else {
            return plannedDepth
        }
        var area = 0.0
        for (a, b) in zip(points, points.dropFirst()) {
            let dt = b.time - a.time
            guard dt > 0 else { continue }
            area += (a.depth + b.depth) / 2.0 * dt
        }
        return area / (last.time - first.time)
    }

    // MARK: - Profile Data

    private var descentProfile: [ProfilePoint] {
        let steps = 5
        return (0...steps).map { i in
            let progress = Double(i) / Double(steps)
            return ProfilePoint(time: progress * descentTime, depth: progress * plannedDepth)
        }
    }

    private var bottomProfile: [ProfilePoint] {
        let startTime = descentTime
        return [
            ProfilePoint(time: startTime, depth: plannedDepth),
            ProfilePoint(time: startTime + plannedTime, depth: plannedDepth)
        ]
    }

    private var ascentProfile: [ProfilePoint] {
        let startTime = descentTime + plannedTime
        let safetyStopDepth = 5.0
        let safetyStopTime = 3.0

        let raw = [
            ProfilePoint(time: startTime, depth: plannedDepth),
            ProfilePoint(time: startTime + (plannedDepth - safetyStopDepth) / 9.0, depth: safetyStopDepth),
            ProfilePoint(time: startTime + (plannedDepth - safetyStopDepth) / 9.0 + safetyStopTime, depth: safetyStopDepth),
            ProfilePoint(time: startTime + ascentTime, depth: 0)
        ]
        // v1.1.7 (감사): 계획 수심이 5m(안전정지 수심)면 상승 이동 시간이 0이라 같은 time의 점이 중복돼
        //   ForEach(id: \.time) 중복 ID가 되던 문제 — 연속 중복 time 제거.
        var points: [ProfilePoint] = []
        for pt in raw where points.last?.time != pt.time {
            points.append(pt)
        }
        return points
    }
}

// MARK: - Thin Slider (프리미엄 리디자인 — 얇은 트랙 + 작은 thumb)
// v1.1.4 (2026-07): 네이티브 Slider의 두꺼운 트랙/큰 thumb 대신 얇은 트랙(4pt) + 작은 흰 thumb(22pt).
//   라이트/다크 모두: 흰 thumb + 미세 그림자·틴트 스트로크로 어느 표면에서도 분리. step 스냅 + 접근성 조절 액션 유지.
struct ThinSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var tint: Color = DiveColors.statCyan
    var trackHeight: CGFloat = 4
    var thumbSize: CGFloat = 22
    /// v1.1.7 (감사): VoiceOver 라벨/값 — 값은 표시 단위로 포맷된 문자열(피트 사용자 등). nil이면 내부 값 낭독(레거시).
    var a11yLabel: String? = nil
    var a11yValue: String? = nil

    private func stepped(_ raw: Double) -> Double {
        let s = (raw / step).rounded() * step
        return min(max(s, range.lowerBound), range.upperBound)
    }

    private func applyLocation(_ x: CGFloat, travel: CGFloat, span: Double) {
        let loc = min(max(x - thumbSize / 2, 0), travel)
        let f = travel > 0 ? Double(loc / travel) : 0
        let newValue = stepped(range.lowerBound + f * span)
        if newValue != value { value = newValue }
    }

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, thumbSize + 1)
            let span = range.upperBound - range.lowerBound
            let fraction = span > 0 ? CGFloat((value - range.lowerBound) / span) : 0
            let clamped = min(max(fraction, 0), 1)
            let travel = width - thumbSize
            let fillWidth = clamped * travel + thumbSize / 2

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(DiveColors.iphoneMuted)
                    .frame(height: trackHeight)
                Capsule()
                    .fill(tint)
                    .frame(width: fillWidth, height: trackHeight)
                Circle()
                    .fill(Color.white)
                    .frame(width: thumbSize, height: thumbSize)
                    // Phase 1 (Pressure Slate): 그림자 제거 — 분리는 스트로크로.
                    .overlay(Circle().stroke(tint.opacity(0.35), lineWidth: 1))
                    .offset(x: clamped * travel)
            }
            // 시각 thumb는 22pt 유지, 탭 대상은 44pt로 확장 (HIG 최소 히트 영역).
            .frame(height: 44)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            // v1.1.7 (2026-08 실사용 점검): ScrollView 안 슬라이더 제스처 정리.
            //   · 탭(SpatialTapGesture) → 해당 위치로 점프 (기존 '터치다운 즉시 점프' 대체)
            //   · 가로 팬(UIPanGestureRecognizer, 첫 이동이 세로면 begin 거부) → 값 추적. 세로 스크롤은 인식기가 실패해
            //     ScrollView가 그대로 스크롤한다(SwiftUI DragGesture는 simultaneous여도 슬라이더 위에서 시작한 스크롤을 막았음).
            //   이전 .gesture(DragGesture(minimumDistance: 0))는 슬라이더 위에서 시작한 스크롤을 통째로 먹고
            //   터치다운 위치로 값을 점프시켰다(5개 슬라이더가 있는 플래너에서 오조작 빈발).
            .gesture(
                HorizontalPanGesture { x, state in
                    switch state {
                    case .began, .changed, .ended:
                        applyLocation(x, travel: travel, span: span)
                    default:
                        break
                    }
                }
            )
            .simultaneousGesture(
                SpatialTapGesture()
                    .onEnded { g in
                        applyLocation(g.location.x, travel: travel, span: span)
                    }
            )
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityLabel(Text(a11yLabel ?? ""))
        .accessibilityValue(Text(a11yValue ?? "\(Int(value))"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(value + step, range.upperBound)
            case .decrement: value = max(value - step, range.lowerBound)
            default: break
            }
        }
    }
}

// MARK: - Horizontal Pan (UIKit recognizer — 세로 스크롤과 공존)

/// v1.1.7: ScrollView 안 커스텀 슬라이더용 가로 전용 팬. 첫 이동 속도가 세로 우세면 begin을 거부해 인식기가 실패하고
///   UIScrollView 팬이 스크롤을 가져간다. 콜백은 뷰 로컬 x 좌표 + 상태.
@available(iOS 18.0, *)
struct HorizontalPanGesture: UIGestureRecognizerRepresentable {
    var onUpdate: (CGFloat, UIGestureRecognizer.State) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer()
        g.delegate = context.coordinator
        g.maximumNumberOfTouches = 1
        return g
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        onUpdate(context.converter.localLocation.x, recognizer.state)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y)
        }
    }
}

// MARK: - Supporting Types

struct ProfilePoint: Hashable {
    let time: Double
    let depth: Double
}

enum GasType: String, CaseIterable, Identifiable {
    case air
    case nitrox

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .air: return "gas.air".localized + " (21%)"
        case .nitrox: return "gas.nitrox".localized
        }
    }
}

// MARK: - Planner pure decisions (v2.1 전체 점검 — 뷰의 private 속성은 테스트가 부를 수 없어 밖으로 뺐다)

/// 플래너 수심의 **표시 단위 정수 격자**. 저장은 항상 미터다.
enum PlannerDepthGrid {
    /// 슬라이더 범위(표시 단위). 두 슬라이더 호출부의 리터럴과 같아야 한다(테스트가 소스로 대조).
    static func sliderRange(for unit: DepthUnit) -> ClosedRange<Double> {
        unit == .feet ? 17...137 : 5...42
    }

    /// 격자 위의 값이 변환 왕복(0.3048 × 3.28084 = 1.000000032) 오차로 한 칸 올라가지 않게 하는 허용치.
    /// 60 ft = 18.288 m를 다시 피트로 바꾸면 60.0000019 ft — 그대로 올림하면 61이 된다.
    static let gridTolerance = 1e-4

    /// 저장된 미터 수심을 `unit`의 정수 격자로 옮긴다(단위 변경 시). 올림 후 슬라이더 범위로 자른다.
    ///
    /// v2.1 (2026-09-22, 전체 점검): 올림인 이유 — RDP 조회는 '같거나 다음 큰 열'이라 입력보다
    ///   얕은 값에 착지하면 NDL이 늘어난다(60 ft → 18 m로 반올림하면 20 m 열이 18 m 열이 된다).
    ///   상한에서 자르는 42 m → 137 ft(41.76 m)는 같은 42 m 열이라 조회가 얕아지지 않는다.
    static func snappedMeters(_ meters: Double, to unit: DepthUnit) -> Double {
        guard meters.isFinite else { return meters }
        let range = sliderRange(for: unit)
        let display = UnitConversion.depthValue(meters, unit: unit)
        let stepped = (display - gridTolerance).rounded(.up)
        let clamped = min(max(stepped, range.lowerBound), range.upperBound)
        return unit == .feet ? UnitConversion.depthInMeters(fromFeet: clamped) : clamped
    }
}

/// 나이트록스 MOD의 **화면 표기 = 판정 기준**.
///
/// v2.1 (2026-09-22, 전체 점검): 한계는 내림해서 적는다(미터 0.1 m, 피트 정수). 반올림은 피트에서
///   한계를 넘는 값을 적었고(EAN32 110.7 → "111 ft"), 정확한 double과의 비교는 IEEE 오차로
///   적힌 값 자체를 오류로 만들었다(EAN28 39.99999999999999 → "40.0 m"인데 40 m가 초과).
///   판정은 적힌 값을 슬라이더와 같은 변환으로 미터로 되돌린 것과 비교하므로 둘이 정확히 일치한다.
enum PlannerMODLimit {
    /// 내림 전 IEEE 오차 흡수(표시 단위). 이 허용치와 변환 계수 차(3.28084 vs 1/0.3048)를 합쳐도
    /// 적힌 한계가 정확한 MOD를 넘는 양은 수 µm 이하다.
    static let floorTolerance = 1e-6

    /// 화면에 적는 MOD를 미터로(피트면 정수 피트를 슬라이더와 같은 변환으로 되돌린 값).
    static func limitMeters(modMeters: Double, unit: DepthUnit) -> Double {
        // 비정상 값(0 이하·NaN)은 내림하지 않는다 — NaN은 0으로 보아 어떤 계획 수심도 초과로 판정되게 한다.
        guard modMeters.isFinite, modMeters > 0 else { return modMeters.isFinite ? modMeters : 0 }
        switch unit {
        case .feet:
            let feet = (UnitConversion.depthInFeet(fromMeters: modMeters) + floorTolerance).rounded(.down)
            return UnitConversion.depthInMeters(fromFeet: feet)
        case .meters:
            return (modMeters * 10.0 + floorTolerance).rounded(.down) / 10.0
        }
    }

    /// 계획 수심이 화면에 적힌 MOD를 넘는가.
    static func exceeds(depthMeters: Double, modMeters: Double, unit: DepthUnit) -> Bool {
        depthMeters > limitMeters(modMeters: modMeters, unit: unit)
    }
}

/// 경고 카드 헤더의 강조 수준 — 카드 안에 실제로 그려지는 가장 높은 행과 같아야 한다.
enum PlannerWarningsHeader {
    enum Level: Equatable { case info, warning, error }

    /// v2.1 (2026-09-22, 전체 점검): 연속 다이빙(<10분 휴식) 행은 `.warning`으로 그려지는데 헤더
    ///   판정에서 빠져 있어, 그 행이 유일한 주의일 때 헤더만 회색 info로 남았다.
    static func level(planHasError: Bool, tankInsufficient: Bool, rdp: RDPTable.PlanResult) -> Level {
        if planHasError { return .error }
        if tankInsufficient
            || rdp.safetyStopRequired
            || rdp.minimumSurfaceIntervalViolation != nil
            || rdp.treatedAsContinuousDive {
            return .warning
        }
        return .info
    }
}

/// 목표 수심 아래 'RDP 조회 열' 안내의 종류.
enum PlannerDepthNote: Equatable {
    case none
    /// 표시한 수심이 다음 큰 열로 올림됨
    case roundedUp(tableDepth: Int)
    /// 나이트록스: 이 다이빙의 EAD → 열
    case ead(eadMeters: Double, tableDepth: Int)
    /// 연속 다이빙: 열이 더 깊은 이전 다이빙에서 옴
    case continuous(tableDepth: Int)

    /// - Parameters:
    ///   - actualDepth: 실제 계획 수심(m)
    ///   - eadDepth: RDP 조회 수심(m) — 공기면 actualDepth와 같다
    ///   - tableDepth: 평가 결과의 조회 열
    ///
    /// v2.1 (2026-09-22, 전체 점검):
    ///   · 연속 다이빙이면 열이 **더 깊은 이전 다이빙**의 것일 수 있다(RDPTable.evaluate의 `max(…)`).
    ///     그때 이 다이빙의 EAD를 옆에 적으면 "EAD 14.1 m → RDP 25 m 열"처럼 성립할 수 없는 매핑이 됐다.
    ///   · 올림 여부를 **표시 단위**로 비교한다. 종전에는 미터 반올림끼리 비교해, 피트 화면에서
    ///     45 ft(13.7 m)가 14 m(46 ft) 열로 올림돼도 안내가 없었다. 미터 정수 수심에서는 결과가 같다.
    static func resolve(actualDepth: Double, eadDepth: Double, tableDepth: Int?,
                        isNitrox: Bool, treatedAsContinuousDive: Bool, unit: DepthUnit) -> PlannerDepthNote {
        guard let td = tableDepth else { return .none }
        if treatedAsContinuousDive, RDPTable.tableDepth(forDepthMeters: eadDepth) != td {
            return .continuous(tableDepth: td)
        }
        if isNitrox { return .ead(eadMeters: eadDepth, tableDepth: td) }
        let shown = Int(UnitConversion.depthValue(actualDepth, unit: unit).rounded())
        let column = Int(UnitConversion.depthValue(Double(td), unit: unit).rounded())
        return shown != column ? .roundedUp(tableDepth: td) : .none
    }
}

/// 프로필 차트의 수심축 눈금.
enum PlannerDepthAxis {
    /// 피트면 둥근 피트 값(5/10/20/30/50 ft 간격, 5칸 이하)의 눈금을 **미터로** 돌려준다 — 차트 데이터가 미터다.
    /// 미터면 nil(Swift Charts 자동 눈금 — 이미 둥근 미터에 선다).
    static func tickMeters(maxDepthMeters: Double, unit: DepthUnit) -> [Double]? {
        guard unit == .feet, maxDepthMeters.isFinite, maxDepthMeters > 0 else { return nil }
        let maxFeet = UnitConversion.depthInFeet(fromMeters: maxDepthMeters)
        let step = [5.0, 10.0, 20.0, 30.0, 50.0].first { maxFeet / $0 <= 5 } ?? 50.0
        let count = Int(((maxFeet + PlannerDepthGrid.gridTolerance) / step).rounded(.down))
        return (0...count).map { UnitConversion.depthInMeters(fromFeet: Double($0) * step) }
    }
}

/// 경고 카드 RDP 규칙 문구의 값.
enum PlannerRDPText {
    /// RDP 최대 상승 속도 — 표가 인쇄한 값(18 m/min · 60 ft/min). 형식은 formatAscentRate와 같은 "값 기호/min".
    static func ascentRate(unit: DepthUnit) -> String {
        "\(unit == .feet ? 60 : 18) \(unit.symbol)/min"
    }
}

// MARK: - Result Card

/// 계산 결과 행 — v1.1.4 (2026-06): card-in-card 제거를 위해 카드(배경/테두리)가 아닌 borderless 행.
///   grouped 결과 카드 내부에서 divider로 구분된다. NDL 안전/부족 의미색은 값·아이콘에만 표시.
struct ResultCard: View {
    /// 아이콘 컬럼 너비 — grouped 카드의 Divider 인셋도 이 값을 참조해 텍스트 시작선과 정렬 유지.
    static let iconColumn: CGFloat = 24

    let title: String
    let value: String
    let icon: String
    /// 비상태 결과(평균수심/필요공기/SAC)의 아이콘 색 — 기본 중립.
    var color: Color = DiveColors.iphoneLabelSecondary
    /// NDL 안전(emerald)/부족(rose) 의미색 — 값·아이콘에 표시(테두리/배경 없음). nil이면 완전 중립.
    var statusColor: Color? = nil

    var body: some View {
        let tint = statusColor ?? color
        HStack(spacing: DiveSpacing.md) {
            Image(systemName: icon)
                .font(.body)
                .foregroundColor(tint)
                .frame(width: ResultCard.iconColumn)
            Text(title)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelPrimary)
            Spacer()
            Text(value)
                .font(DiveTypography.Phone.statValue)
                .foregroundColor(statusColor ?? DiveColors.iphoneLabelSecondary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, DiveSpacing.lg)
        .padding(.vertical, DiveSpacing.md)
    }
}

// MARK: - Warning Row

struct WarningRow: View {
    let text: String
    let severity: WarningSeverity

    enum WarningSeverity {
        case error, warning, info

        var color: Color {
            switch self {
            case .error: return DiveColors.statRose
            case .warning: return DiveColors.statAmber
            case .info: return DiveColors.iphoneLabelSecondary
            }
        }

        var icon: String {
            switch self {
            case .error: return "xmark.circle.fill"
            case .warning: return "exclamationmark.triangle.fill"
            case .info: return "info.circle.fill"
            }
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: DiveSpacing.sm) {
            Image(systemName: severity.icon)
                .foregroundColor(severity.color)
                .font(DiveTypography.Phone.caption)

            Text(text)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelPrimary)
        }
    }
}

#Preview {
    NavigationStack {
        DivePlannerView(viewModel: iPhoneDiveViewModel())
    }
}
