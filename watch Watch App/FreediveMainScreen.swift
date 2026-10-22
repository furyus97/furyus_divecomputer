//
//  FreediveMainScreen.swift
//  DiveComputer (Watch)
//
//  v2.0: 프리다이버의 실제 세션 흐름(준비 -> 잠수 -> 회복 -> 반복)을 기준으로 전면 재설계.
//  수심 종목은 Depth Rail, 수면/수동 종목은 Recovery Dial을 중심으로 한 고정 계기판을 사용한다.
//

import SwiftUI

#if os(watchOS)

struct FreediveMainScreen: View {
    @ObservedObject var engine: FreediveStateEngine
    let depthUnit: DepthUnit
    let discipline: FreediveDiscipline

    var depthStyle: FreediveDepthStyle = .cwt
    var onToggleTimer: () -> Void = {}
    var onEndSession: () -> Void = {}
    var onSetLaps: (Int) -> Void = { _ in }

    var targetDepth: Double = 20
    var maxDiveTime: Int = 180
    var staTargetTime: Int = 180
    var dynTargetDistance: Int = 75
    var dynPoolLength: Int = 25
    var dynPoolIsYards: Bool = false      // v2.0 (UX): 야드 풀 — 표시 접미사만, 기록은 m 환산(호출부)
    var capturesDepth: Bool = true
    var isDepthSignalAvailable: Bool = true
    // 수심 신호가 늦다(마지막 수락 측정이 5 s보다 오래됨) — 숫자를 지우지 않고 주의색으로 그린다. 끊김이 앞선다.
    var isDepthSignalDelayed: Bool = false
    var isWaterLockActive: Bool = false
    /// v1.1.7 (2026-09, 캡처 검증): 이 화면이 페이저의 한 페이지로 들어가면 하단에 페이지 점이 겹친다.
    ///   이 화면은 .ignoresSafeArea()로 세이프에어리어를 스스로 무시하므로 바깥에서 준 padding이
    ///   먹지 않는다 — 호스트가 필요한 여백을 값으로 넘기고 여기서 자체 inset에 더한다.
    var extraBottomInset: CGFloat = 0
    /// v2.0 (UX): 센서 게시율(4–10Hz) 실시간 수심 — 잠수 중 큰 수심 숫자/레일이 1Hz 엔진 tick보다
    /// 부드럽게 갱신되도록. nil이면(프리뷰/구 호출부) 엔진 값 폴백. FSM/기록/알람은 엔진 1Hz 그대로.
    ///
    /// v1.1.7 (2026-09 성능): 10Hz 스트림이 DiveViewModel에서 LiveDepthStream으로 분리되면서
    ///   부모(DiveMainView)는 더 이상 100ms마다 재평가되지 않는다. 이 화면만 스트림을 직접
    ///   관찰해 종전의 부드러운 갱신을 유지한다(값·동작 불변, 재렌더 범위만 축소).
    @ObservedObject var depthStream: LiveDepthStream

    @State private var showingEndConfirmation = false

    /// 표시용 수심 — 잠수 중에는 실시간 센서 수심, 그 외에는 엔진 상태값.
    private var displayDepth: Double {
        if engine.phase == .diving { return max(0, depthStream.calcDepth) }
        return engine.currentDepth
    }

    /// 풀 길이 표시 접미사 — 단위 기호(m/yd)라 로컬라이즈 불필요.
    private var poolUnitSymbol: String { dynPoolIsYards ? "yd" : "m" }

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.height < 225
            let isSmallWatch = proxy.size.width < 190
            // 전체 캔버스는 유지하되 실제 Ultra의 둥근 유리 모서리 안쪽에 중요 정보를 둔다.
            // 시뮬레이터가 safeAreaInsets를 0으로 주는 경우에도 실기기 검증값(10/22/6pt)을 하한으로 사용한다.
            let hardwareSideInset = max(proxy.safeAreaInsets.leading, proxy.safeAreaInsets.trailing)
            let horizontalInset: CGFloat = isSmallWatch ? 8 : max(10, min(hardwareSideInset, 14))
            let topInset: CGFloat = isSmallWatch ? 44 : max(22, min(proxy.safeAreaInsets.top, 24))
            let bottomInset: CGFloat = (isSmallWatch ? 5 : max(6, min(proxy.safeAreaInsets.bottom * 0.5, 10)))
                + extraBottomInset

            ZStack {
                Color.black.ignoresSafeArea()
                content(compact: compact, isSmallWatch: isSmallWatch)
                    .padding(.horizontal, horizontalInset)
                    .padding(.top, topInset)
                    .padding(.bottom, bottomInset)
            }
        }
        .ignoresSafeArea()
        // 실제 Water Lock은 시스템이 터치를 차단하지만, 디버그/접근성 경로에서도 같은 계약을 유지한다.
        .allowsHitTesting(!isWaterLockActive)
        .confirmationDialog(
            "freedive.end_session".localized,
            isPresented: $showingEndConfirmation,
            titleVisibility: .visible
        ) {
            Button("freedive.end_session".localized, role: .destructive) {
                onEndSession()
            }
            Button("common.cancel".localized, role: .cancel) { }
        }
    }

    @ViewBuilder
    private func content(compact: Bool, isSmallWatch: Bool) -> some View {
        switch discipline {
        case .depth:
            depthLayout(compact: compact, isSmallWatch: isSmallWatch)
        case .staticApnea:
            manualLayout(compact: compact, isSmallWatch: isSmallWatch, isDynamic: false)
        case .dynamicApnea, .dynamicNoFins:
            manualLayout(compact: compact, isSmallWatch: isSmallWatch, isDynamic: true)
        }
    }

    // MARK: - Shared instrument header

    private func instrumentHeader(compact: Bool) -> some View {
        // v2.1 (2026-09-22, 전체 점검): 간격 6 → 5. CWTB + 신호 기호에서 상태 문구 자리가 56pt였고, 잠긴 수면의
        //   pl 'Powierzchnia'(74pt)가 0.73 하한에 2pt 차이로 걸쳐 있었다. 5pt × 5칸으로 여유를 7pt로 만든다.
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 1)
                .fill(stateColor)
                .frame(width: 3, height: compact ? 12 : 14)

            Text(disciplineCode)
                .font(.system(size: 13, weight: .black, design: .monospaced))
                .foregroundColor(.white)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(2)

            Rectangle()
                .fill(FreediveVisual.hairline)
                .frame(width: 1, height: 11)

            Text(headerStateText)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(stateColor)
                .lineLimit(1)
                .minimumScaleFactor(0.73)
                .layoutPriority(1)

            if showsDepthSignal {
                Image(systemName: isDepthSignalAvailable
                      ? "dot.radiowaves.left.and.right"
                      : "antenna.radiowaves.left.and.right.slash")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(depthSignalColor(live: FreediveVisual.depth))
                    .accessibilityLabel(Text(depthSignalLabelKey.localized))
            }

            // v2.1 (2026-09-22, 전체 점검): 헤더의 자물쇠 기호를 뺀다. 이 화면은 FreediveReferencePager의
            //   제어 페이지로만 마운트되고, 페이저가 모든 페이지(이 페이지 포함) 위에 같은 기호를
            //   상태줄 위치(x 132, y 18)에 이미 그린다 — 페이저의 조건(앱 플래그 || OS 워터락)이 이 화면의
            //   조건(앱 플래그)을 포함한다. 중복 기호가 138pt 헤더에서 15pt를 차지해, 잠긴 수면 상태에서
            //   pl 'Powierzchnia'·ru 'Поверхность'가 0.73 축소로도 들어가지 않았다.

            Spacer(minLength: 0)
        }
        // v1.1.7 (2026-09, 캡처 검증): 헤더가 화면 폭 전체를 쓰면 긴 로케일에서 시스템 시계와
        //   같은 줄에 붙는다(러시아어 "STA | ВОССТАНОВЛЕНИЕ"가 "11:30"에 닿았다). 앱은 시계 위에
        //   그릴 수 없으므로(CLAUDE.md: x 150~193, y 8~28) 헤더를 그 앞에서 끊는다.
        //   205pt 캔버스 기준 x 150 - 좌측 inset(≈12) ≈ 138pt.
        .frame(maxWidth: 138, alignment: .leading)
        .frame(height: compact ? 18 : 21)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Depth disciplines (CWT / CWTB / FIM)

    private func depthLayout(compact: Bool, isSmallWatch: Bool) -> some View {
        VStack(spacing: compact ? 3 : 5) {
            if !isSmallWatch || engine.phase == .diving {
                instrumentHeader(compact: compact)
            }

            if engine.phase == .diving {
                depthDiveInstrument(compact: compact)
            } else if engine.diveCount > 0 {
                depthRecoveryInstrument(compact: compact, isSmallWatch: isSmallWatch)
            } else {
                depthReadyInstrument(compact: compact, isSmallWatch: isSmallWatch)
            }
        }
    }

    private func depthDiveInstrument(compact: Bool) -> some View {
        VStack(spacing: compact ? 3 : 5) {
            HStack(spacing: compact ? 7 : 9) {
                FreediveDepthRail(
                    depth: displayDepth,
                    scale: gaugeScale,
                    unit: depthUnit,
                    accent: depthSignalColor(live: FreediveVisual.depth)
                )
                .frame(width: compact ? 25 : 29)

                VStack(alignment: .leading, spacing: 0) {
                    Text("freedive.col.depth".localized)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(FreediveVisual.label)

                    HStack(alignment: .lastTextBaseline, spacing: 3) {
                        Text(depthString(displayDepth))
                            .font(.system(size: compact ? 56 : 66, weight: .black))
                            .monospacedDigit()
                            .foregroundColor(depthSignalColor(live: .white))
                            .lineLimit(1)
                            .minimumScaleFactor(0.55)
                        Text(depthUnit.symbol)
                            .font(.system(size: 16, weight: .black, design: .monospaced))
                            .foregroundColor(FreediveVisual.depth)
                    }

                    // v2.1 (2026-09-22, 전체 점검): 이 줄에 있던 상승속도 판독(↑ 197ft/min)을 뺀다. 147pt 열에서
                    //   타이머 아이콘·29pt 잠수 시간(`1:23` 72pt)·간격을 빼면 약 30pt가 남는데, 정상 프리다이브
                    //   상승(0.8~1.3 m/s)은 피트로 항상 세 자리(`197ft/min` 67pt, 0.67 축소로도 45pt)라 **상승할
                    //   때마다** 이 줄이 넘쳐 숫자나 잠수 시간이 잘렸다(미터도 `60m/min`이 5pt 초과). 같은 값이
                    //   바로 아래 스트립의 ASCENT 칸에 15pt·같은 색 규칙으로 온전히 있다.
                    HStack(alignment: .lastTextBaseline, spacing: 5) {
                        Image(systemName: "timer")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(FreediveVisual.accent)
                        Text(timeString(engine.currentDiveElapsed))
                            .font(.system(size: compact ? 24 : 29, weight: .black, design: .monospaced))
                            .monospacedDigit()
                            .foregroundColor(FreediveVisual.accent)
                            .lineLimit(1)

                        Spacer(minLength: 0)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)

            metricStrip([
                .init(id: "max", label: "freedive.stat.max".localized,
                      value: depthString(engine.currentDiveMaxDepth) + depthUnit.symbol),
                .init(id: "target", label: "freedive.col.target".localized,
                      value: depthString(targetDepth) + depthUnit.symbol, color: FreediveVisual.accent),
                .init(id: "ascent", label: "freedive.ascent.label".localized,
                      value: ascentArrow.map(ascentDisplayString) ?? zeroAscentString,
                      color: ascentArrow.map(ascentColor) ?? FreediveVisual.label)
            ], compact: compact)
            .padding(.bottom, 6)
        }
    }

    private func depthReadyInstrument(compact: Bool, isSmallWatch: Bool) -> some View {
        VStack(spacing: compact ? 4 : 6) {
            HStack(spacing: compact ? 8 : 10) {
                FreediveDepthRail(
                    depth: 0,
                    scale: max(targetDepth, 20),
                    unit: depthUnit,
                    accent: FreediveVisual.depth
                )
                .frame(width: compact ? 25 : 29)

                VStack(alignment: .leading, spacing: 4) {
                    if isSmallWatch {
                        Text(disciplineCode)
                            .font(.system(size: 10, weight: .black, design: .monospaced))
                            .foregroundColor(FreediveVisual.depth)
                    }
                    Text("label.ready".localized)
                        .font(.system(size: compact ? 34 : 39, weight: .black))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)

                    HStack(spacing: 5) {
                        Image(systemName: "arrow.down.to.line.compact")
                            .font(.system(size: 11, weight: .black))
                        Text("freedive.ready.hint".localized)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(2)
                            .minimumScaleFactor(0.73)
                    }
                    .foregroundColor(FreediveVisual.label)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)

            // v1.1.7 (2026-09, 실기기 전 감사): 스트립 라벨은 계기 어휘를 쓴다. 종전에는 설정
            //   화면의 문장 키를 그대로 재사용했는데("Max dive time" → es "Tiempo máx. de inmersión"
            //   24자), 폭 ~60pt 칸에서 14개 중 7개 로케일이 잘렸다. 짧은 계기 라벨로 교체한다.
            metricStrip([
                .init(id: "target", label: "freedive.col.target".localized,
                      value: depthString(targetDepth) + depthUnit.symbol, color: FreediveVisual.depth),
                .init(id: "limit", label: "freedive.strip.limit".localized,
                      value: timeString(TimeInterval(maxDiveTime)), color: FreediveVisual.accent),
                .init(id: "dives", label: "freedive.stat.dives".localized,
                      value: "0")
            ], compact: compact)

            if isWaterLockActive {
                waterLockStatusDock(compact: compact)
            } else {
                expandedSessionEndButton(hasData: false, compact: compact)
            }
        }
    }

    private func depthRecoveryInstrument(compact: Bool, isSmallWatch: Bool) -> some View {
        VStack(spacing: compact ? 3 : 5) {
            HStack(spacing: compact ? 8 : 10) {
                FreediveRecoveryDial(
                    elapsed: engine.surfaceIntervalElapsed,
                    recommended: engine.recommendedSurfaceInterval,
                    elapsedText: siElapsedString,
                    isEnough: siEnough,
                    size: isSmallWatch ? 58 : (compact ? 78 : 91)
                )

                VStack(alignment: .leading, spacing: compact ? 4 : 6) {
                    HStack(spacing: 4) {
                        if isSmallWatch {
                            Text(disciplineCode)
                                .font(.system(size: 9, weight: .black, design: .monospaced))
                                .foregroundColor(.white)
                        }
                        Image(systemName: siEnough ? "checkmark.circle.fill" : "lungs.fill")
                            .font(.system(size: 13, weight: .bold))
                        if !isSmallWatch {
                            // v2.1 (2026-09-22, 전체 점검): 제어 페이지 전용 축약 키 — 84pt 열에서 아이콘을 뺀 폭에
                            //   맞춰 측정했다(Audit21W3watchfreediveTests). 일반 키 `freedive.rest.surface`는 9개 로케일이 잘렸다.
                            Text(FreediveDisplayRules.restHeaderKey(isEnough: siEnough).localized)
                                .font(.system(size: 13, weight: .black))
                                .lineLimit(1)
                                .minimumScaleFactor(0.66)
                        }
                    }
                    .foregroundColor(siColor)

                    // v2.1 (2026-09-22, 전체 점검): 권장 미만일 때 값은 **남은 휴식(카운트다운)**이다 — 라벨도 그렇게
                    //   말한다. 종전 라벨 'Target'은 이 카운트다운을 휴식 목표로 읽히게 해, 휴식이 모자라는 쪽으로
                    //   오독됐다(FreediveDisplayRules.restValueLabelKey 참조).
                    technicalValue(
                        label: FreediveDisplayRules.restValueLabelKey(isEnough: siEnough).localized,
                        value: siEnough ? siElapsedString : siRemainingString,
                        color: siColor
                    )

                    technicalValue(
                        label: FreediveDisplayRules.lastDiveLabelKey.localized,
                        value: lastDiveDepthAndTime,
                        color: .white
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)

            metricStrip([
                .init(id: "max", label: "freedive.stat.max".localized,
                      value: depthString(engine.sessionMaxDepth) + depthUnit.symbol),
                .init(id: "last", label: "freedive.stat.last".localized,
                      value: timeString(engine.lastDiveDuration)),
                .init(id: "dives", label: "freedive.stat.dives".localized,
                      value: "\(engine.diveCount)", color: FreediveVisual.accent)
            ], compact: compact)

            if isWaterLockActive {
                waterLockStatusDock(compact: compact)
            } else {
                expandedSessionEndButton(hasData: true, compact: compact)
            }
        }
    }

    // MARK: - STA / DYN / DNF

    private func manualLayout(compact: Bool, isSmallWatch: Bool, isDynamic: Bool) -> some View {
        VStack(spacing: compact ? 3 : 5) {
            if !isSmallWatch {
                instrumentHeader(compact: compact)
            }

            if engine.isManualDiveActive {
                manualRunInstrument(compact: compact, isSmallWatch: isSmallWatch, isDynamic: isDynamic)
            } else if engine.diveCount > 0 {
                manualRecoveryInstrument(compact: compact, isSmallWatch: isSmallWatch, isDynamic: isDynamic)
            } else {
                manualReadyInstrument(compact: compact, isSmallWatch: isSmallWatch, isDynamic: isDynamic)
            }
        }
    }

    private func manualReadyInstrument(compact: Bool, isSmallWatch: Bool, isDynamic: Bool) -> some View {
        let state = isDynamic ? "dyn.start".localized : "sta.ready".localized
        return VStack(spacing: compact ? 3 : 5) {
            FreediveTimerDial(
                elapsed: 0,
                target: TimeInterval(isDynamic ? 60 : staTargetTime),
                valueText: timeString(0),
                stateText: isSmallWatch ? disciplineCode + " / " + state : state,
                accent: FreediveVisual.accent,
                cyclesEveryMinute: isDynamic,
                size: isSmallWatch ? 70 : (compact ? 93 : 106)
            )
            .frame(maxHeight: .infinity)

            metricStrip(manualMetrics(isDynamic: isDynamic), compact: compact)
            manualActionDock(compact: compact, isDynamic: isDynamic, isRecovery: false)
        }
    }

    private func manualRunInstrument(compact: Bool, isSmallWatch: Bool, isDynamic: Bool) -> some View {
        let reachedTarget = !isDynamic && engine.currentDiveElapsed >= TimeInterval(staTargetTime)
        let dialColor = reachedTarget ? FreediveVisual.recovery : FreediveVisual.accent
        let state = isDynamic
            ? String(format: "dyn.rep_count".localized, engine.diveCount + 1)
            : String(format: "sta.hold_number".localized, engine.diveCount + 1)
        let compactState = disciplineCode + " / #\(engine.diveCount + 1)"

        return VStack(spacing: compact ? 3 : 5) {
            FreediveTimerDial(
                elapsed: engine.currentDiveElapsed,
                target: TimeInterval(isDynamic ? 60 : staTargetTime),
                valueText: timeString(engine.currentDiveElapsed),
                stateText: isSmallWatch ? compactState : state,
                accent: dialColor,
                cyclesEveryMinute: isDynamic,
                size: isSmallWatch ? 70 : (compact ? 93 : 106)
            )
            .frame(maxHeight: .infinity)

            metricStrip(manualMetrics(isDynamic: isDynamic), compact: compact)

            if isWaterLockActive {
                actionButtonDock(
                    title: (isDynamic ? "dyn.stop" : "sta.stop").localized,
                    systemName: "stop.fill"
                )
            } else {
                Button {
                    onToggleTimer()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "stop.fill")
                        Text((isDynamic ? "dyn.stop" : "sta.stop").localized)
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                    }
                    .font(.system(size: 14, weight: .black))
                    .foregroundColor(FreediveVisual.accent)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(FreediveVisual.accent.opacity(0.10))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(FreediveVisual.accent.opacity(0.75), lineWidth: 1)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("a11y.freedive_stop_action".localized))
            }
        }
    }

    private func manualRecoveryInstrument(compact: Bool, isSmallWatch: Bool, isDynamic: Bool) -> some View {
        VStack(spacing: compact ? 3 : 5) {
            HStack(spacing: compact ? 8 : 10) {
                FreediveRecoveryDial(
                    elapsed: engine.surfaceIntervalElapsed,
                    recommended: engine.recommendedSurfaceInterval,
                    elapsedText: siElapsedString,
                    isEnough: siEnough,
                    size: isSmallWatch ? 58 : (compact ? 72 : (isDynamic ? 80 : 88))
                )

                VStack(alignment: .leading, spacing: compact ? 3 : 5) {
                    HStack(spacing: 4) {
                        if isSmallWatch {
                            Text(disciplineCode)
                                .font(.system(size: 9, weight: .black, design: .monospaced))
                                .foregroundColor(.white)
                        }
                        Image(systemName: siEnough ? "checkmark.circle.fill" : "lungs.fill")
                            .font(.system(size: 12, weight: .bold))
                        if !isSmallWatch {
                            Text((isDynamic ? "dyn.recovery" : "sta.recovery").localized)
                                .font(.system(size: 12, weight: .black))
                                .lineLimit(1)
                                .minimumScaleFactor(0.67)
                        }
                    }
                    .foregroundColor(siColor)

                    technicalValue(
                        label: (isDynamic ? "dyn.last_time" : "sta.last").localized,
                        value: timeString(engine.lastDiveDuration),
                        color: .white
                    )

                    technicalValue(
                        label: (isDynamic ? "dyn.distance" : "sta.best").localized,
                        value: isDynamic ? lastDistanceString : bestDurationString,
                        color: isDynamic ? FreediveVisual.depth : FreediveVisual.accent
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)

            if isDynamic {
                if isWaterLockActive {
                    lockedLapRow()
                } else {
                    lapStepperRow(compact: compact)
                }
            } else {
                metricStrip([
                    .init(id: "reps", label: "sta.reps".localized,
                          value: "\(engine.diveCount)", color: FreediveVisual.accent),
                    .init(id: "last", label: "sta.last".localized,
                          value: timeString(engine.lastDiveDuration)),
                    .init(id: "best", label: "sta.best".localized,
                          value: bestDurationString)
                ], compact: compact)
            }

            manualActionDock(compact: compact, isDynamic: isDynamic, isRecovery: true)
        }
    }

    @ViewBuilder
    private func manualActionDock(compact: Bool, isDynamic: Bool, isRecovery: Bool) -> some View {
        if isWaterLockActive {
            // v2.1 (2026-09-22, 전체 점검): 수면에서 잠겨 있으면 끝내는 방법(크라운)도 적는다 — actionButtonDock 주석.
            actionButtonDock(
                title: primaryManualActionTitle(isDynamic: isDynamic, isRecovery: isRecovery),
                systemName: "play.fill",
                showsEndHint: true
            )
        } else {
            HStack(spacing: 6) {
                sessionEndIconButton(hasData: engine.diveCount > 0, compact: compact)

                Button {
                    onToggleTimer()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 12, weight: .black))
                        Text(primaryManualActionTitle(isDynamic: isDynamic, isRecovery: isRecovery))
                            .font(.system(size: 13, weight: .black))
                            .lineLimit(1)
                            .minimumScaleFactor(0.62)
                    }
                    .foregroundColor(.black)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(FreediveVisual.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(primaryManualActionTitle(isDynamic: isDynamic, isRecovery: isRecovery)))
            }
        }
    }

    /// 워터락 중 DYN 랩 입력은 터치가 풀린 뒤에만 가능하다. 잠긴 동안에는 기록 상태만 표시한다.
    private func lockedLapRow() -> some View {
        let laps = engine.subDives.last?.lapCount ?? 0
        return HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text("dyn.lap".localized)
                    .font(FreediveVisual.metricLabel)
                    .foregroundColor(FreediveVisual.label)
                Text(laps > 0
                     ? "\(laps) x \(dynPoolLength)\(poolUnitSymbol) = \(laps * dynPoolLength)\(poolUnitSymbol)"
                     : String(format: "freedive.lap.target_ref".localized, dynTargetDistance, poolUnitSymbol))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(laps > 0 ? .white : FreediveVisual.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.73)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "lock.fill")
                .font(.system(size: 13, weight: .black))
                .foregroundColor(FreediveVisual.label)
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 8)
        .background(FreediveVisual.panel)
        .overlay(alignment: .top) { Rectangle().fill(FreediveVisual.hairline).frame(height: 1) }
        .overlay(alignment: .bottom) { Rectangle().fill(FreediveVisual.hairline).frame(height: 1) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("label.water_lock_on".localized))
    }

    private func lapStepperRow(compact: Bool) -> some View {
        let laps = engine.subDives.last?.lapCount ?? 0
        // v2.1 (2026-09-22, 전체 점검): 이 열은 약 50pt라 `3 x 25m = 75m`(88pt)·`Target 75 m`(75pt)이 모든
        //   로케일에서 잘렸다. 결과 거리만 적는다 — 규칙과 근거는 FreediveDisplayRules.lapStepperText.
        let row = FreediveDisplayRules.lapStepperText(
            laps: laps, poolLength: dynPoolLength,
            targetDistance: dynTargetDistance, unitSymbol: poolUnitSymbol)

        return HStack(spacing: 5) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.labelKey.localized)
                    .font(FreediveVisual.metricLabel)
                    .foregroundColor(FreediveVisual.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Text(row.value)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(row.isEntered ? .white : FreediveVisual.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.73)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            lapButton(systemName: "minus", enabled: laps > 0, compact: compact) {
                guard laps > 0 else { return }
                onSetLaps(laps - 1)
                WKInterfaceDevice.current().play(.click)
            }
            .accessibilityLabel(Text("a11y.freedive_lap_minus".localized))

            Text("\(laps)")
                .font(.system(size: 18, weight: .black, design: .monospaced))
                .monospacedDigit()
                .foregroundColor(laps > 0 ? .white : FreediveVisual.label)
                .frame(width: 22)

            lapButton(systemName: "plus", enabled: true, compact: compact) {
                onSetLaps(laps + 1)
                WKInterfaceDevice.current().play(.click)
            }
            .accessibilityLabel(Text("a11y.freedive_lap_plus".localized))
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 5)
        .background(FreediveVisual.panel)
        .overlay(alignment: .top) { Rectangle().fill(FreediveVisual.hairline).frame(height: 1) }
        .overlay(alignment: .bottom) { Rectangle().fill(FreediveVisual.hairline).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("a11y.freedive_laps".localized))
        .accessibilityValue(Text("\(laps)"))
    }

    private func lapButton(
        systemName: String,
        enabled: Bool,
        compact: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .black))
                .foregroundColor(enabled ? .white : FreediveVisual.muted)
                .frame(width: 44, height: 44)
                .background(Color.white.opacity(enabled ? 0.09 : 0.04))
                .clipShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    // MARK: - Session controls

    /// 수심 종목은 출수/재입수를 자동 감지한다. 워터락 중에는 버튼 대신 비대화형 상태 계기만 보인다.
    ///
    /// v1.1.7 (2026-09, 2차 감사): **세션을 끝내는 방법을 화면에 적는다.** 종전 문구는 "WATER LOCK ON
    ///   … AUTO"와 하강 화살표뿐이어서, 잠긴 다이버는 잠수 감지가 자동이라는 것만 알 수 있었다.
    ///   크라운으로 잠금을 풀면(watchOS 9+는 길게 누르기) 종료 확인이 뜬다는 사실이 어디에도 없었다 —
    ///   프리다이브는 수면 복귀로 끝나지 않으므로, 그 문장이 없으면 끝내는 방법 자체가 없는 셈이다.
    ///
    /// v2.1 (2026-09-22, 전체 점검): 첫 줄 라벨을 제어 페이지 전용 축약 키 `freedive.control.water_lock`
    ///   ('LOCKED' / 'GESPERRT' / 'БЛОКИРОВКА' …)로 바꾼다. 도크 안쪽 163pt에서 자물쇠·AUTO·간격을 빼면
    ///   라벨에 약 84pt가 남는데, 일반 키 `label.water_lock_on`은 es 'BLOQUEO POR AGUA ACTIVO' 166pt 등
    ///   8개 로케일이 0.73 축소로도 들어가지 않았다(그 키는 스쿠버 화면이 계속 쓴다). 둘째 줄 ru 안내문
    ///   ('Поверните колёсико, чтобы завершить' 199pt)은 번역을 줄였다 — 잠긴 다이버에게 세션을 끝내는
    ///   방법을 알려 주는 유일한 문장이라 목적어가 잘려서는 안 된다. 두 줄 모두 44pt 도크 안에 남는다
    ///   (도크가 커지면 회복 다이얼 줄의 높이가 91pt 다이얼보다 작아진다).
    private func waterLockStatusDock(compact: Bool) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 11, weight: .black))
                Text("freedive.control.water_lock".localized)
                    .font(.system(size: compact ? 11 : 12, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.73)

                Spacer(minLength: 4)

                Image(systemName: "arrow.down.to.line.compact")
                    .font(.system(size: 11, weight: .black))
                    .foregroundColor(FreediveVisual.depth)
                Text("AUTO")
                    .font(.system(size: 11, weight: .black, design: .monospaced))
                    .foregroundColor(FreediveVisual.depth)
            }
            HStack(spacing: 4) {
                Image(systemName: "digitalcrown.press.fill")
                    .font(.system(size: 9, weight: .bold))
                Text("freedive.waterlock.end_hint".localized)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
        }
        .foregroundColor(FreediveVisual.label)
        .padding(.horizontal, 11)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(FreediveVisual.panel)
        .overlay {
            RoundedRectangle(cornerRadius: 7)
                .stroke(FreediveVisual.hairline, lineWidth: 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("label.water_lock_on".localized))
        .accessibilityValue(Text("freedive.ready.hint".localized))
    }

    /// STA/DYN은 얕은 수심만으로 시작 시점을 판별할 수 없으므로 Water Lock 중 Action Button을 사용한다.
    ///
    /// v1.1.7 (2026-09, 출시 감사): **액션 버튼이 없는 기종을 위한 대체 안내.** STA/DYN은 수심 센서가
    ///   필요 없어 비-Ultra 워치에서도 세션이 성립하는데(설치는 모든 기종에 된다), 그 기기에는 액션
    ///   버튼이 없다. 종전 문구는 존재하지 않는 버튼만 가리켜 Water Lock 중 타이머를 멈출 방법이
    ///   화면에서 사라졌다. 그 경우 모든 워치에서 통하는 '크라운을 길게 눌러 잠금 해제' 안내로 바꾼다
    ///   (v2.1 2026-09-25: 종전 '돌려'는 watchOS 8 이하 제스처였다 — Apple Support 108352).
    ///
    /// v2.1 (2026-09-22, 전체 점검): **수면(준비·회복)에서 잠긴 STA/DYN 도크에도 끝내는 방법을 적는다.**
    ///   v1.1.7 2차 감사가 수심 종목 도크(waterLockStatusDock)에만 'Turn Crown to finish'를 넣어, STA/DYN은
    ///   잠긴 수면에서 화면에 보이는 유일한 조작이 'ACTION ▶ NEXT REP'였다 — 끝내려고 액션 버튼을 누르면
    ///   새 홀드가 시작된다. 세션 종료는 여전히 크라운으로 잠금을 푸는 것(수면에서 FreediveWaterLockPolicy가
    ///   확인창을 띄운다)이고 새 제스처는 없다. 워터락 중에는 확인창을 띄우지 않는다는 계약도 그대로다.
    ///   진행 중 홀드의 도크(`showsEndHint: false`)에는 넣지 않는다 — 홀드 중 해제는 확인창을 띄우지 않는다.
    ///   액션 버튼이 없는 기종은 첫 줄이 이미 크라운을 가리키고(해제하면 같은 확인창), 같은 제스처를 두 줄이
    ///   다른 결과로 적으면 모순으로 읽히므로 넣지 않는다. 두 줄이어도 44pt 도크 안에 남는다(19 + 3 + 12 + 8).
    private func actionButtonDock(title: String, systemName: String, showsEndHint: Bool = false) -> some View {
        let endHint = showsEndHint && DiveSensorManager.hasActionButton
        return VStack(spacing: 3) {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 1)
                    .fill(FreediveVisual.accent)
                    .frame(width: 4, height: 19)
                Text(DiveSensorManager.hasActionButton ? "ACTION" : "freedive.waterlock.crown".localized)
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .foregroundColor(FreediveVisual.accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Spacer(minLength: 4)

                Image(systemName: DiveSensorManager.hasActionButton ? systemName : "digitalcrown.press.fill")
                    .font(.system(size: 11, weight: .black))
                Text(title)
                    .font(.system(size: 13, weight: .black))
                    .lineLimit(1)
                    .minimumScaleFactor(0.62)
            }
            .foregroundColor(.white)

            if endHint {
                HStack(spacing: 4) {
                    Image(systemName: "digitalcrown.press.fill")
                        .font(.system(size: 9, weight: .bold))
                    Text("freedive.waterlock.end_hint".localized)
                        .font(.system(size: 10, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                }
                .foregroundColor(FreediveVisual.label)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, endHint ? 4 : 0)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(FreediveVisual.accent.opacity(0.10))
        .overlay {
            RoundedRectangle(cornerRadius: 7)
                .stroke(FreediveVisual.accent.opacity(0.65), lineWidth: 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("label.water_lock_on".localized))
        .accessibilityValue(Text(endHint ? title + ", " + "freedive.waterlock.end_hint".localized : title))
    }

    private func expandedSessionEndButton(hasData: Bool, compact: Bool) -> some View {
        Button {
            requestSessionEnd(hasData: hasData)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: hasData ? "stop.circle.fill" : "xmark")
                    .font(.system(size: 12, weight: .black))
                Text((hasData ? "freedive.end_session" : "common.cancel").localized)
                    .font(.system(size: 13, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(FreediveVisual.panel)
            .overlay {
                RoundedRectangle(cornerRadius: 7)
                    .stroke(FreediveVisual.hairline, lineWidth: 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text((hasData ? "a11y.freedive_end" : "common.cancel").localized))
    }

    private func sessionEndIconButton(hasData: Bool, compact: Bool) -> some View {
        Button {
            requestSessionEnd(hasData: hasData)
        } label: {
            Image(systemName: hasData ? "stop.circle.fill" : "xmark")
                .font(.system(size: 15, weight: .black))
                .foregroundColor(.white)
                .frame(width: 44, height: 44)
                .background(FreediveVisual.panel)
                .overlay {
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(FreediveVisual.hairline, lineWidth: 1)
                }
                .clipShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text((hasData ? "a11y.freedive_end" : "common.cancel").localized))
    }

    private func requestSessionEnd(hasData: Bool) {
        if hasData {
            showingEndConfirmation = true
        } else {
            onEndSession()
        }
    }

    // MARK: - Metrics

    private func metricStrip(_ metrics: [FreediveMetric], compact: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(metrics.enumerated()), id: \.element.id) { index, metric in
                VStack(spacing: 1) {
                    Text(metric.label)
                        .font(FreediveVisual.metricLabel)
                        .foregroundColor(FreediveVisual.label)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(metric.value)
                        .font(.system(size: compact ? 14 : 15, weight: .black, design: .monospaced))
                        .monospacedDigit()
                        .foregroundColor(metric.color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.58)
                }
                .frame(maxWidth: .infinity)

                if index < metrics.count - 1 {
                    Rectangle()
                        .fill(FreediveVisual.hairline)
                        .frame(width: 1, height: compact ? 25 : 30)
                }
            }
        }
        .frame(height: compact ? 36 : 42)
        .background(FreediveVisual.panel)
        .overlay(alignment: .top) { Rectangle().fill(FreediveVisual.hairline).frame(height: 1) }
        .overlay(alignment: .bottom) { Rectangle().fill(FreediveVisual.hairline).frame(height: 1) }
    }

    private func technicalValue(label: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(FreediveVisual.metricLabel)
                .foregroundColor(FreediveVisual.label)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(value)
                .font(.system(size: 16, weight: .black, design: .monospaced))
                .monospacedDigit()
                .foregroundColor(color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }

    private func manualMetrics(isDynamic: Bool) -> [FreediveMetric] {
        if isDynamic {
            let depthValue: String
            let depthColor: Color
            if !capturesDepth {
                depthValue = "--"
                depthColor = FreediveVisual.label
            } else if !isDepthSignalAvailable {
                depthValue = "--"
                depthColor = FreediveVisual.danger
            } else {
                depthValue = depthString(displayDepth) + depthUnit.symbol
                depthColor = depthSignalColor(live: FreediveVisual.depth)   // 늦으면 주의색(숫자는 그대로)
            }

            return [
                .init(id: "depth", label: "freedive.col.depth".localized,
                      value: depthValue, color: depthColor),
                .init(id: "target", label: "freedive.col.target".localized,
                      value: "\(dynTargetDistance)\(poolUnitSymbol)", color: FreediveVisual.accent),
                .init(id: "pool", label: "dyn.pool".localized,
                      value: "\(dynPoolLength)\(poolUnitSymbol)")
            ]
        }

        return [
            .init(id: "best", label: "sta.best".localized,
                  value: bestDurationString),
            .init(id: "target", label: "freedive.col.target".localized,
                  value: timeString(TimeInterval(staTargetTime)), color: FreediveVisual.accent),
            .init(id: "reps", label: "sta.reps".localized,
                  value: "\(engine.diveCount)")
        ]
    }

    // MARK: - Display state

    private var disciplineCode: String {
        switch discipline {
        case .depth: return depthStyle.rawValue
        case .staticApnea: return "STA"
        case .dynamicApnea: return "DYN"
        case .dynamicNoFins: return "DNF"
        }
    }

    private var headerStateText: String {
        if engine.phase == .diving {
            switch discipline {
            case .depth:
                // v2.1 (2026-09-22, 전체 점검): 잠수 중 헤더는 번호만 — FreediveDisplayRules.depthDivingHeaderText 참조.
                //   `freedive.status.diving`(ru 'Погружение 12' 85pt)은 CWTB 헤더의 남은 폭(≈56pt)에 들어가지 않았다.
                return FreediveDisplayRules.depthDivingHeaderText(diveNumber: engine.diveCount + 1)
            case .staticApnea:
                return String(format: "sta.hold_number".localized, engine.diveCount + 1)
            case .dynamicApnea, .dynamicNoFins:
                return String(format: "dyn.rep_count".localized, engine.diveCount + 1)
            }
        }

        guard engine.diveCount > 0 else {
            return discipline == .staticApnea ? "sta.ready".localized : "label.ready".localized
        }

        switch discipline {
        case .depth: return "freedive.status.surface".localized
        case .staticApnea: return "sta.recovery".localized
        case .dynamicApnea, .dynamicNoFins: return "dyn.recovery".localized
        }
    }

    private var stateColor: Color {
        if engine.phase == .diving { return FreediveVisual.accent }
        if engine.diveCount == 0 { return FreediveVisual.depth }
        return siColor
    }

    private var showsDepthSignal: Bool {
        discipline.usesDepthSensor
            || (discipline.isDynamicFamily && engine.isManualDiveActive && capturesDepth)
    }

    // 수심 신호 상태의 색 — 끊김 위험색, 늦음 주의색(이 화면이 휴식 부족·상승 주의에 쓰는 앰버), 아니면 그 자리의 평소 색.
    private func depthSignalColor(live: Color) -> Color {
        if !isDepthSignalAvailable { return FreediveVisual.danger }
        return isDepthSignalDelayed ? FreediveVisual.accent : live
    }

    private var depthSignalLabelKey: String {
        if !isDepthSignalAvailable { return "freedive.alert.sensor_lost" }
        return isDepthSignalDelayed ? "alarm.sensor_delay" : "freedive.col.depth"
    }

    private func primaryManualActionTitle(isDynamic: Bool, isRecovery: Bool) -> String {
        if isRecovery {
            return (isDynamic ? "dyn.next_rep" : "sta.next_rep").localized
        }
        return (isDynamic ? "dyn.start" : "sta.start").localized
    }

    // MARK: - Value formatting

    private var gaugeScale: Double {
        let maxMeters = max(engine.sessionMaxDepth, displayDepth, targetDepth, 18)
        return ceil(maxMeters / 10) * 10
    }

    private func depthString(_ meters: Double) -> String {
        let value = depthUnit == .feet ? UnitConversion.depthInFeet(fromMeters: meters) : meters
        // v1.1.7 (2026-09, 출시 감사): String(format:)은 항상 마침표를 찍는다. 독일어·프랑스어·러시아어
        //   등에서는 소수 구분자가 쉼표라 "28.4"가 오표기다(CLAUDE.md의 기존 계약 — 이 화면만 예외였다).
        // v2.1 (2026-09-22, 단위 점검): 피트는 정수다 — 앱의 다른 모든 표면(계기 페이지·스쿠버 화면·로그북,
        //   UnitConversion.formatDepth의 관례)이 그렇다. 이 컨트롤 페이지만 소수 1자리라 피트 사용자의 목표 수심이
        //   `98.4ft`로, 바로 옆 계기 페이지의 `98`과 다르게 찍혔다. 값의 변환 자체는 원래 맞았다.
        return UnitConversion.decimal(value, fractionDigits: depthUnit == .feet ? 0 : 1)
    }

    private func timeString(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private var bestDurationString: String {
        guard let best = engine.subDives.map(\.duration).max() else { return "--" }
        return timeString(best)
    }

    private var lastDistanceString: String {
        guard let distance = engine.subDives.last?.distance, distance > 0 else { return "--" }
        // v1.1.7 (2026-09, 출시 감사): 저장 단위는 **항상 미터**다 — 호출부가
        //   `poolMeters = dynPoolLength × (야드 ? 0.9144 : 1)`로 환산해 setLapsForLastDive에 넘긴다
        //   (DiveMainView.swift:413). 그래서 값에 그냥 "yd"를 붙이면 야드 풀에서 8% 낮은 숫자가
        //   야드인 척 표시된다(50 m를 "50yd"로). 표시 단위로 되돌린 뒤 기호를 붙인다.
        let shown = dynPoolIsYards ? distance / 0.9144 : distance
        return "\(Int(shown.rounded()))\(poolUnitSymbol)"
    }

    private var lastDiveDepthAndTime: String {
        let depth = depthString(engine.lastDiveMaxDepth) + depthUnit.symbol
        return depth + " / " + timeString(engine.lastDiveDuration)
    }

    private var siEnough: Bool {
        engine.recommendedSurfaceInterval > 0
            && engine.surfaceIntervalElapsed >= engine.recommendedSurfaceInterval
    }

    private var siElapsedString: String {
        timeString(engine.surfaceIntervalElapsed)
    }

    private var siRemainingString: String {
        timeString(max(0, engine.recommendedSurfaceInterval - engine.surfaceIntervalElapsed))
    }

    private var siColor: Color {
        siEnough ? FreediveVisual.recovery : FreediveVisual.accent
    }

    private var ascentArrow: Double? {
        engine.ascentRate > FreediveThresholds.ascentDisplayDeadzone ? engine.ascentRate : nil
    }

    private func ascentColor(_ metersPerSecond: Double) -> Color {
        if metersPerSecond <= FreediveThresholds.ascentSlowMax { return FreediveVisual.recovery }
        if metersPerSecond >= FreediveThresholds.ascentFastMin { return FreediveVisual.danger }
        return FreediveVisual.accent
    }

    /// v2.0 (2026-09, 전체 감사): **차원을 통일한다 — 항상 분당.**
    ///   종전에는 미터 사용자에게 m/s, 피트 사용자에게 ft/min을 찍어, 같은 계기 한 칸의 표시 차원이
    ///   단위 설정에 따라 바뀌었다. 같은 상승이 1.0(m/s)과 197(ft/min)로 보인다 — 197배 차이다.
    ///   앱의 스쿠버 계기는 이미 m/min·ft/min으로 통일돼 있고(ScubaMainScreenV2), 상승속도 경보
    ///   임계값(9/12/15)도 분당 기준이라 분당이 이 앱의 규약이다.
    private func ascentDisplayString(_ metersPerSecond: Double) -> String {
        let perMinute = metersPerSecond * 60
        let value = depthUnit == .feet ? perMinute * 3.28084 : perMinute
        // 로케일 소수 구분자 적용(위 depthString과 같은 이유). 분당 값은 정수로 충분하다.
        return "\(UnitConversion.decimal(value, fractionDigits: 0))\(depthUnit.symbol)/min"
    }

    private var zeroAscentString: String {
        "\(UnitConversion.decimal(0, fractionDigits: 0))\(depthUnit.symbol)/min"
    }
}

/// 센서 권한 확인 중이거나 수심 종목을 시작할 수 없을 때 기본 계기판 대신 노출한다.
/// 엔진 세션이 시작되기 전 0m/READY 화면이 실제 세션처럼 보이는 것을 막는 상태 화면이다.
struct FreediveSessionStartupScreen: View {
    let discipline: FreediveDiscipline
    let depthStyle: FreediveDepthStyle
    let statusText: String
    let isBlocked: Bool
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 10) {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(isBlocked ? FreediveVisual.danger : FreediveVisual.accent)
                        .frame(width: 3, height: 14)
                    Text("FREEDIVE")
                        .font(.system(size: 12, weight: .black, design: .monospaced))
                        .foregroundColor(.white)
                        .fixedSize(horizontal: true, vertical: false)
                    Text(disciplineCode)
                        .font(.system(size: 11, weight: .black, design: .monospaced))
                        .foregroundColor(FreediveVisual.accent)
                    Spacer(minLength: 0)
                }

                Spacer(minLength: 0)

                ZStack {
                    Circle()
                        .stroke(FreediveVisual.hairline, lineWidth: 4)
                        .frame(width: 72, height: 72)

                    if isBlocked {
                        Image(systemName: "antenna.radiowaves.left.and.right.slash")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundColor(FreediveVisual.danger)
                    } else {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(FreediveVisual.accent)
                    }
                }

                Text(statusText)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(isBlocked ? .white : FreediveVisual.label)
                    .multilineTextAlignment(.center)
                    // v2.0 (UX, 42mm): 독일어 등 긴 번역이 2줄에서 말줄임돼 핵심 문장(HealthKit 안내)이
                    //   잘렸다 — 4줄 + 축소 허용으로 시작 차단 사유가 항상 온전히 보이게(안내문 완결성 우선).
                    .lineLimit(4)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)

                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .black))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, minHeight: 41)
                        .background(FreediveVisual.panel)
                        .overlay {
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(FreediveVisual.hairline, lineWidth: 1)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("common.cancel".localized))
            }
            .padding(.horizontal, 10)
            .padding(.top, 4)
            .padding(.bottom, 8)
        }
    }

    private var disciplineCode: String {
        switch discipline {
        case .depth: return depthStyle.rawValue
        case .staticApnea: return "STA"
        case .dynamicApnea: return "DYN"
        case .dynamicNoFins: return "DNF"
        }
    }
}

// MARK: - Technical freedive components

private enum FreediveVisual {
    static let accent = Color(red: 1.00, green: 0.58, blue: 0.00)
    static let depth = Color(red: 0.20, green: 0.86, blue: 0.94)
    static let recovery = Color(red: 0.20, green: 0.84, blue: 0.38)
    static let danger = Color(red: 1.00, green: 0.24, blue: 0.22)
    static let label = Color(red: 0.78, green: 0.80, blue: 0.82)
    static let muted = Color(red: 0.46, green: 0.48, blue: 0.50)
    static let panel = Color.white.opacity(0.075)
    static let hairline = Color.white.opacity(0.23)
    static let metricLabel = Font.system(size: 10, weight: .bold)
}

private struct FreediveMetric {
    let id: String
    let label: String
    let value: String
    var color: Color = .white
}

private struct FreediveDepthRail: View {
    let depth: Double
    let scale: Double
    let unit: DepthUnit
    let accent: Color

    var body: some View {
        GeometryReader { geo in
            let topInset: CGFloat = 10
            let bottomInset: CGFloat = 8
            let usableHeight = max(1, geo.size.height - topInset - bottomInset)
            let fraction = min(max(depth / max(scale, 1), 0), 1)
            let markerY = topInset + usableHeight * CGFloat(1 - fraction)

            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(FreediveVisual.hairline)
                    .frame(width: 2, height: usableHeight)
                    .offset(x: 7, y: topInset)

                Rectangle()
                    .fill(accent)
                    .frame(width: 2, height: usableHeight * CGFloat(fraction))
                    .offset(x: 7, y: topInset + usableHeight * CGFloat(1 - fraction))

                ForEach(0..<9, id: \.self) { index in
                    let major = index.isMultiple(of: 2)
                    let y = topInset + usableHeight * CGFloat(index) / 8
                    Rectangle()
                        .fill(major ? Color.white.opacity(0.55) : FreediveVisual.hairline)
                        .frame(width: major ? 8 : 5, height: 1)
                        .offset(x: 7, y: y)
                }

                Circle()
                    .fill(Color.black)
                    .overlay(Circle().stroke(accent, lineWidth: 2))
                    .frame(width: 9, height: 9)
                    .offset(x: 3.5, y: markerY - 4.5)
                    // Phase 1 (Pressure Slate): 라이브 수치 암시적 애니메이션 금지(E-4) — easeOut 제거.

                Text(scaleLabel)
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .foregroundColor(FreediveVisual.label)
                    .lineLimit(1)
                    .minimumScaleFactor(1)
                    .offset(x: 17, y: 2)

                Text("0")
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .foregroundColor(FreediveVisual.label)
                    .offset(x: 17, y: geo.size.height - 13)
            }
        }
        .accessibilityHidden(true)
    }

    private var scaleLabel: String {
        let value = unit == .feet ? UnitConversion.depthInFeet(fromMeters: scale) : scale
        return "\(Int(value.rounded()))"
    }
}

private struct FreediveRecoveryDial: View {
    let elapsed: TimeInterval
    let recommended: TimeInterval
    let elapsedText: String
    let isEnough: Bool
    let size: CGFloat

    private var progress: Double {
        guard recommended > 0 else { return 0 }
        return min(max(elapsed / recommended, 0), 1)
    }

    private var color: Color {
        isEnough ? FreediveVisual.recovery : FreediveVisual.accent
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(FreediveVisual.hairline, lineWidth: 5)

            Circle()
                .trim(from: 0, to: max(progress, 0.012))
                .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .butt))
                .rotationEffect(.degrees(-90))

            ForEach(0..<12, id: \.self) { index in
                Rectangle()
                    .fill(index.isMultiple(of: 3) ? Color.white.opacity(0.55) : FreediveVisual.hairline)
                    .frame(width: 1, height: index.isMultiple(of: 3) ? 6 : 4)
                    .offset(y: -(size / 2 - 4))
                    .rotationEffect(.degrees(Double(index) * 30))
            }

            VStack(spacing: 1) {
                Image(systemName: isEnough ? "checkmark" : "lungs.fill")
                    .font(.system(size: 10, weight: .black))
                    .foregroundColor(color)
                Text(elapsedText)
                    .font(.system(size: size < 80 ? 18 : 21, weight: .black, design: .monospaced))
                    .monospacedDigit()
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("freedive.rest.elapsed".localized))
        .accessibilityValue(Text(elapsedText))
    }
}

private struct FreediveTimerDial: View {
    let elapsed: TimeInterval
    let target: TimeInterval
    let valueText: String
    let stateText: String
    let accent: Color
    let cyclesEveryMinute: Bool
    let size: CGFloat

    private var progress: Double {
        if cyclesEveryMinute {
            return elapsed.truncatingRemainder(dividingBy: 60) / 60
        }
        guard target > 0 else { return 0 }
        return min(max(elapsed / target, 0), 1)
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(FreediveVisual.hairline, lineWidth: 4)

            Circle()
                .trim(from: 0, to: max(progress, 0.01))
                .stroke(accent, style: StrokeStyle(lineWidth: 4, lineCap: .square))
                .rotationEffect(.degrees(-90))

            ForEach(0..<12, id: \.self) { index in
                Rectangle()
                    .fill(index.isMultiple(of: 3) ? Color.white.opacity(0.62) : FreediveVisual.hairline)
                    .frame(width: 1, height: index.isMultiple(of: 3) ? 7 : 4)
                    .offset(y: -(size / 2 - 4))
                    .rotationEffect(.degrees(Double(index) * 30))
            }

            VStack(spacing: 2) {
                Text(valueText)
                    .font(.system(size: size < 80 ? 28 : (size < 100 ? 36 : 43),
                                  weight: .black, design: .monospaced))
                    .monospacedDigit()
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.58)
                Text(stateText)
                    .font(.system(size: 9, weight: .black))
                    .foregroundColor(accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.89)
            }
            .padding(.horizontal, size < 80 ? 2 : 10)
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("a11y.freedive_timer".localized))
        .accessibilityValue(Text(valueText))
    }
}

#endif
