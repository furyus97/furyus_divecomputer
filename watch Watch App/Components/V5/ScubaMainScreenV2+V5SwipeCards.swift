//
//  ScubaMainScreenV2+V5SwipeCards.swift
//  DiveComputer (Watch)
//
//  v5.0 (2026-05-28): 4장 page (Crown 전환) — 메인/COMPASS/INFO/TANK
//  v5 q (2026-05-28): Phase 11-7 — 사용되지 않는 카드(GAS/AI/CURRENT/LOGBOOK) 및 helper 제거
//

import SwiftUI
import SwiftData

#if os(watchOS)

extension ScubaMainScreenV2 {

    // MARK: - Card: COMPASS (page 1)
    // v1.1.6 (2026-07, 사용자 참고이미지 기준 전면 재구성): 위→아래 단일 시선 흐름
    //   Heading(대) → Direction → 얇은 Arc(보조) → DEPTH(히어로, 최대) → 하단 3열(NDL/Tank/TTS 동일 폭).
    //   Arc는 Depth보다 절대 두드러지지 않게 얇고 옅게. 러버 ▲·Direction은 화면 중심축 정렬.
    /// 크라운 페이지 5 — 가스/탱크. 시안 언어로 통일(검정 + 헤어라인 밴드 + 좌측 정렬 계기).
    ///
    /// v1.1.7 (2026-09, 오너 요청): 종전 카드는 탱크 그림 + 좌우 2단이라 다른 페이지와 규칙이 달랐고,
    ///   무엇보다 **채워지는 탱크 그림**이 추정치를 측정값처럼 보이게 했다(v5 r 주석이 경계한 바로 그 오해).
    ///   이제 숫자만 쓴다: GTR을 판독부에, 압력·가스를 2셀 밴드에, 안전 유보를 하단 밴드에.
    ///
    /// ⚠️ 이 페이지의 모든 압력은 **추정치**다. 이 앱에는 트랜스미터가 없다 — 하단의
    ///    "SPG로 확인" 문구는 장식이 아니라 이 화면이 성립하기 위한 조건이므로 절대 지우지 말 것.
    var v5SwipeCardTank: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / 205, geo.size.height / 251)
            let fittedW = 205 * scale
            let fittedH = 251 * scale
            let est = gasEstimate
            let low = est?.belowReserve ?? false

            ZStack(alignment: .topLeading) {
                Color.black
                ZStack(alignment: .topLeading) {
                    Color.black

                    // ── 판독부: 다이빙 중이면 GTR, 아니면 시작 압력 ──
                    VStack(alignment: .leading, spacing: -5) {
                        // v2.0 (감사): 알람 중에는 이 줄을 원인 칩이 통째로 쓴다 — 히어로(v5ReferenceDepthReadout)와 같은 규칙.
                        //   V5 경로는 상단 알람 배너가 꺼져 있고 원인 칩은 히어로에만 있었다. 이 페이지는 수심을
                        //   한 글자도 그리지 않아 '수심 숫자의 색+펄스'라는 V5의 알람 신호가 통째로 비껴갔다 —
                        //   가스를 보려고 여기 머문 다이버에게 천장 위반·ppO₂·급상승 CRITICAL이 걸려도 햅틱뿐이었다.
                        //   워터락 중 크라운은 잠금해제라 페이지를 넘길 수 없고, 재하강 시 워터락이 자동 재잠금된다.
                        //   ⚠️ GTR 숫자 색은 건드리지 않는다 — 그 빨강은 '예비압 이하'라는 가스 상태 신호다.
                        //   상승속도 알람에 GTR을 빨갛게 칠하면 있지도 않은 가스 부족을 말하게 된다.
                        //   라벨 줄 폭은 x 12~148 = 136pt로 히어로(102pt)보다 넓어 칩이 축소 없이 들어간다.
                        HStack(alignment: .firstTextBaseline, spacing: V5TankReadout.spacing) {
                            if let code = alarmCauseCode {
                                v5Flashing(v5AlarmCauseChip(code))
                                // 2.2 (lane watchui 리뷰 minor): 칩이 라벨 줄을 차지해도 **추정 표식은 남는다.** 배터리·CNS·DECO·
                                //   SENSOR DELAY 칩은 오래 떠 있고, 그동안 값은 '>99'(포화, '~' 없음)일 수 있다 — 첫 버전은 그때 숫자 옆에
                                //   추정이라는 말이 하단 고지 말고는 없었다. GAS TIME·min은 접고 `EST` 코드만 칩 뒤에 둔다(깜박이지 않는다).
                                //   폭: 칩은 136 − 3 − EST ≈ 109pt를 받는다 — 칩이 원래 들어가야 하는 히어로 라벨 줄(102pt)보다 넓어,
                                //   히어로에 드는 칩은 여기서도 더 줄지 않는다(GasPageEstimateTests가 워치 UIFont로 잰다).
                                if est != nil {
                                    Text(V5TankReadout.estimateCode)
                                        .font(.system(size: V5TankReadout.labelSize, weight: .heavy))
                                        .foregroundColor(low ? DiveColors.v5AccentRed : DiveColors.v5ReferenceBlue)
                                        .lineLimit(1)
                                        .fixedSize()
                                }
                            } else if est != nil {
                                // 2.2 (오너 결정 2026-09-27 §2·§4): GTR은 트랜스미터 잔압이 아니라 **추정치**다 — 하단 바에서
                                //   빠지고 이 페이지에만 남는 대신, 판독부 라벨이 그 성격을 먼저 말한다: `EST` + GAS TIME + min.
                                //   `EST`는 이 페이지의 START·EST·GAS·RESERVE와 같은 비로컬라이즈 다이브 코드다(밴드 2의 'EST bar'와
                                //   같은 말). 값의 '~'는 0~99분에만 붙고 포화 표기 '>99'(GasDisplay 단일 소스)에는 없어서, 가장 안심되는
                                //   값을 보일 때 추정 고지가 숫자에서 사라진다 — 라벨이 그 몫을 진다. 하단의 'SPG로 확인' 고지는 그대로다.
                                //   축소하지 않는다(fixedSize) — 세 조각의 폭은 V5TankReadoutTests가 14개 로케일에서 워치 UIFont로 잰다.
                                Text(V5TankReadout.estimateCode)
                                    .font(.system(size: V5TankReadout.labelSize, weight: .heavy))
                                    .foregroundColor(low ? DiveColors.v5AccentRed : DiveColors.v5ReferenceBlue)
                                    .lineLimit(1)
                                    .fixedSize()
                                Text("label.gas_est_time".localized)
                                    .font(.system(size: V5TankReadout.labelSize, weight: .heavy))
                                    .foregroundColor(low ? DiveColors.v5AccentRed : DiveColors.v5ReferenceBlue)
                                    .lineLimit(1)
                                    .fixedSize()
                                Text("min")
                                    .font(.system(size: V5TankReadout.unitSize, weight: .bold))
                                    .foregroundColor(DiveColors.v5LabelGray)
                                    .lineLimit(1)
                                    .fixedSize()
                            } else {
                                Text("label.tank_start".localized)
                                    .font(.system(size: 11.5, weight: .heavy))
                                    .foregroundColor(low ? DiveColors.v5AccentRed : DiveColors.v5ReferenceBlue)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)   // 바닥 8.6pt
                                Text("bar")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(DiveColors.v5LabelGray)   // v1.1.7: 단위 회색 통일
                            }
                        }
                        // GTR은 GasDisplay가 ≤3자로 고정한다(GasDisplayTests) — 행 폭이 값에 따라 변하지 않는다.
                        Text(est.map { GasDisplay.valueText($0.gasTimeRemainingMin) }
                             ?? "\(Int(tankConfig.startBar))")
                            .font(.system(size: 60, weight: .semibold))   // v1.1.7: 기본 SF, 히어로와 같은 급
                            .foregroundColor(low ? DiveColors.v5AccentRed : .white)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                    // 히어로와 같은 규칙: 판독부 라벨 줄은 x 148을 넘지 않는다(시스템 시계 x≥150).
                    .frame(width: V5TankReadout.width, height: 78, alignment: .topLeading)
                    .position(x: 80, y: 62)   // x 12~148
                    // 2.2 (오너 결정 §2): VoiceOver도 GTR을 추정으로 읽는다 — '가스 잔여 시간, 약 N분, 추정 — SPG 확인'
                    //   (복수형 .stringsdict, 클램프 전 실제 분). 종전 .combine은 '~42'·'>99'를 기호째 읽었다.
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(v5TankReadoutA11yLabel))

                    // ── v2.2 (lane B): 산소 노출 — 판독부 오른쪽의 빈 칸(V5OxygenColumn). ──
                    //   이 페이지에 새 줄을 더하지 않는다: 판독부 라벨 줄은 x 148에서 끝나고(시계 규칙), 그 오른쪽 x 151~196 ·
                    //   y 34~100은 비어 있다 — 시스템 시계 글자 **아래**(2.2 2026-09-28: 실측 바닥 화면 y 33.5·34.5 —
                    //   WatchSystemClockZone. 종전 주석의 'y 8~28'을 믿고 y 30에서 시작해 CNS 라벨이 시계에 붙었다). 같은 시안 언어 — 짧은 세로 헤어라인 하나,
                    //   라벨 왼쪽 위 · 값 아래, 채운 타일 없음. 라벨 CNS/OTU는 START·EST·GAS와 같은 비로컬라이즈 다이브 약어이고,
                    //   VoiceOver는 로컬라이즈 문장을 읽는다. 값은 축소도 말줄임도 없이 들어가야 한다(OxygenExposureDisplayTests가 실측).
                    //   색은 상태 술어 뒤에서만 — CNS가 주의(80 %)·치명(100 %) 임계에 닿았을 때만 주황·빨강(알람 임계와 같은 값).
                    Rectangle()
                        .fill(DiveColors.v5ReferenceRule)
                        .frame(width: 0.7, height: V5OxygenColumn.ruleHeight)
                        .position(x: V5OxygenColumn.ruleX, y: V5OxygenColumn.ruleCenterY)
                    //   v2.2 (cns 레인, 오너 결정 §3): 잔류를 모르면 '—'(데이터 부족 — 0으로 가정하지 않는다), 모델 범위(ppO₂ 1.6 bar)를
                    //   넘은 다이브면 CNS 라벨 줄에 빨간 삼각형. 다이브 밖에서 '—'를 탭하면 설명이 뜬다.
                    v5O2Cell(label: V5OxygenColumn.cnsLabel, unit: "%",
                             value: OxygenExposureDisplay.valueText(oxygenCNSPercent, known: oxygenCNSKnown),
                             valueColor: v5CnsValueColor,
                             a11yLabel: "a11y.cns_exposure".localized,
                             modelRangeMarker: oxygenModelRangeExceeded)
                        .frame(width: V5OxygenColumn.width, height: V5OxygenColumn.cellHeight)
                        .position(x: V5OxygenColumn.centerX, y: V5OxygenColumn.cnsCenterY)
                    v5O2Cell(label: V5OxygenColumn.otuLabel, unit: V5OxygenColumn.otuUnit,
                             value: OxygenExposureDisplay.valueText(oxygenOTU24h, known: oxygenOTU24hKnown),
                             valueColor: (oxygenOTU24h == nil || !oxygenOTU24hKnown) ? DiveColors.v5LabelGray : .white,
                             a11yLabel: "a11y.otu_24h".localized)
                        .frame(width: V5OxygenColumn.width, height: V5OxygenColumn.cellHeight)
                        .position(x: V5OxygenColumn.centerX, y: V5OxygenColumn.otuCenterY)
                    //   리뷰(2026-09-27): 탭 대상은 설명을 띄울 수 있을 때만 뷰에 있다. 자식의 탭 제스처는 DiveMainView 루트의
                    //   `.onTapGesture { handleTap() }`보다 우선하므로, 늘 붙어 있으면 이 영역에서 더블탭(Ready 토글)이 먹히지 않았다.
                    if v5OffersOxygenExplanation {
                        Color.clear
                            .frame(width: V5OxygenColumn.width, height: V5OxygenColumn.cellHeight * 2)
                            .contentShape(Rectangle())
                            .position(x: V5OxygenColumn.centerX, y: (V5OxygenColumn.topY + V5OxygenColumn.bottomY) / 2)
                            .onTapGesture { oxygenInfoPresented = true }
                            .accessibilityHidden(true)
                    }

                    v5RefHLine(y: 101)
                    v5RefHLine(y: 165)
                    v5RefHLine(y: 215)
                    Rectangle()
                        .fill(DiveColors.v5ReferenceRule)
                        .frame(width: 0.7, height: 114)
                        .position(x: 102.5, y: 158)

                    // ── 밴드 2: 시작 압력 | 예상 잔여 ──
                    // v1.1.7 (2026-09, 감사): START(설정값)·RESERVE(상수)는 EST(유일한 실시간 추정)와
                    //   같은 굵기·크기로 그리면 넷 다 계기처럼 보인다. 설정·상수는 한 단 낮춘다.
                    v5RefCell(label: "START", unit: "bar", value: "\(Int(tankConfig.startBar))",
                              labelColor: DiveColors.v5ReferenceBlue, valueColor: .white, valueSize: 24, valueWeight: .regular)
                        .frame(width: 88, height: 60)
                        .position(x: 58, y: 133)
                    v5RefCell(label: "EST", unit: "bar",
                              value: est.map { "~\(Int($0.remainingBar))" } ?? "--",
                              labelColor: DiveColors.v5ReferenceBlue,
                              valueColor: est == nil ? DiveColors.v5LabelGray
                                        : (low ? DiveColors.v5AccentRed : .white))
                        .frame(width: 88, height: 60)
                        .position(x: 147, y: 133)

                    // ── 밴드 3: 가스 | 예비 ──
                    v5RefCell(label: "GAS", unit: nil, value: v5GasLabelText,
                              labelColor: DiveColors.v5ReferenceBlue,
                              valueColor: DiveColors.v5ReferenceGas, valueSize: 22)
                        .frame(width: 88, height: 46)
                        .position(x: 58, y: 190)
                    v5RefCell(label: "RESERVE", unit: "bar",
                              value: "\(Int(GasEstimator.reserveBar))",
                              labelColor: DiveColors.v5ReferenceBlue, valueColor: .white, valueSize: 20, valueWeight: .regular)
                        .frame(width: 88, height: 46)
                        .position(x: 147, y: 190)

                    // ── 하단 밴드: 안전 유보. 트랜스미터가 없다는 사실을 매번 말한다. ──
                    // v1.1.7 (2026-09, 감사): 주황 고정 → 상태 없을 때 회색.
                    //   v5AccentOrange는 NDL 경고·상승속도 주의·경고 알람 칩이 쓰는 '주의' 토큰이다.
                    //   상태와 무관하게 늘 켜져 있으면 그 토큰의 의미가 희석되고, 이 화면에서는 늘
                    //   경보가 하나 떠 있는 것처럼 보였다(프로젝트 규약: 의미색은 상태 술어 뒤에만).
                    //   문구 자체는 이 화면의 존재 조건이므로 그대로 두고, 색만 예비 이하일 때 켠다.
                    Text(est != nil ? "label.gas_est_verify".localized
                                    : "label.tank_no_transmitter".localized)
                        .font(.system(size: 9.5, weight: .heavy))
                        .foregroundColor(low ? DiveColors.v5AccentOrange : DiveColors.v5LabelGray)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)   // 바닥 8.1pt
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        // v2.0 (2026-09, 전체 감사): 울트라 좌·우 하단 곡면 컷 밖으로 뺀다.
                        //   종전 박스는 x 11.5~193.5 / y 216~240이라, 아래쪽 줄이 곡면 안쪽으로
                        //   좌우 각 **12.7pt** 들어가 첫 글자가 잘렸다(코너 반경 = 화면폭의 0.284,
                        //   205pt 캔버스에서 58.2pt; 아래 가장자리에서 d만큼 위의 안전 여백은
                        //   R - sqrt(R² - (R-d)²) — y=240에서 24.2pt다).
                        //   이 문구는 '트랜스미터가 없다'는 안전 유보라 이 화면이 존재하기 위한
                        //   조건이지 장식이 아니다(CLAUDE.md). 잘리면 안 된다.
                        //   폭 154 / y 214~238이면 최악 높이(y=238)의 침식 21.5pt 대비 좌우 각 +4.0pt 여유.
                        //   14개 로케일 실측(CoreText, SF Pro 9.5pt heavy, 2줄): 154pt에서 전부 축소 없이 들어간다.
                        .frame(width: 154, height: 24, alignment: .leading)
                        .position(x: 102.5, y: 226)
                }
                .frame(width: 205, height: 251)
                .scaleEffect(scale, anchor: .topLeading)
                .offset(x: (geo.size.width - fittedW) / 2, y: (geo.size.height - fittedH) / 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            //   리뷰(2026-09-27): 표시 조건은 탭 대상과 같은 술어다 — Ready·다이브에 들어가는 렌더에서 알림이 내려간다(워터락 아래에서
            //   OK를 누를 수 없는 알림이 READY 오버레이를 덮지 않게). onChange는 Ready가 끝났을 때 알림이 다시 올라오지 않게 상태를 지운다.
            .alert("a11y.cns_exposure".localized,
                   isPresented: Binding(get: { oxygenInfoPresented && v5OffersOxygenExplanation },
                                        set: { oxygenInfoPresented = $0 })) {
                Button("button.ok".localized, role: .cancel) {}
            } message: {
                Text("o2.insufficient_data_explanation".localized)
            }
            .onChange(of: v5OffersOxygenExplanation) { _, offers in
                if !offers { oxygenInfoPresented = false }
            }
        }
    }

    /// v2.2 (cns 레인 리뷰): '—' 설명의 탭 대상·알림 표시 조건 — 한 술어(OxygenExposureDisplay.offersInsufficientDataExplanation).
    var v5OffersOxygenExplanation: Bool {
        OxygenExposureDisplay.offersInsufficientDataExplanation(
            isDiving: isDiving, isReadyMode: isReadyMode, cnsKnown: oxygenCNSKnown, otuKnown: oxygenOTU24hKnown)
    }

    /// 2.2 (오너 결정 §2): 가스 페이지 판독부의 VoiceOver 문장. 다이빙 중(추정이 있음)이면 GTR 복수형 낭독 — '추정 · SPG 확인'을
    ///   모국어로 함께 읽고 분 수는 클램프 전 실제 값이다(화면의 '>99'가 아니라 140). 계산 불가(음수)는 '추정 불가'.
    ///   다이빙 전이면 설정 시작 압력. 알람 원인 칩이 라벨 줄을 대신하고 있으면 그 코드를 먼저 읽는다.
    ///   이 두 키(a11y.bar.gtr_*)는 2.2 lane D가 하단 바 GTR 칸용으로 만들었고, GTR이 바에서 빠지며 이 페이지로 옮겨 왔다.
    var v5TankReadoutA11yLabel: String {
        var parts: [String] = []
        if let code = alarmCauseCode { parts.append(code) }
        if let estimate = gasEstimate {
            parts.append(estimate.gasTimeRemainingMin >= 0
                         ? String(format: "a11y.bar.gtr_minutes".localized, locale: .current, estimate.gasTimeRemainingMin)
                         : "a11y.bar.gtr_unavailable".localized)
        } else {
            parts.append("\("label.tank_start".localized) \(Int(tankConfig.startBar)) bar")
        }
        return parts.joined(separator: ", ")
    }

    /// v2.2 (lane B): CNS 값 색 — 알람 임계와 같은 상태 술어(OxygenExposureDisplay.cnsLevel) 뒤에서만 의미색.
    ///   v2.2 (cns 레인): 잔류를 모르면(하한) 주의·치명 밑에서는 회색 '—' — 하한이 80·100 %를 넘었으면 그 색이다(실제도 넘었다).
    var v5CnsValueColor: Color {
        switch OxygenExposureDisplay.cnsLevel(oxygenCNSPercent) {
        case .critical: return DiveColors.v5AccentRed
        case .caution:  return DiveColors.v5AccentOrange
        case .normal:   return oxygenCNSKnown ? .white : DiveColors.v5LabelGray
        case .unknown:  return DiveColors.v5LabelGray
        }
    }

    /// v2.2 (lane B): 산소 노출 칸 — 라벨(+단위) 위, 값 아래, 좌측 정렬. v5RefCell과 같은 규칙이지만 폭이 좁아 값을
    ///   축소하지 않고(`fixedSize`) 폭 예산을 테스트로 보장한다 — 축소 허용이 곧 말줄임 허용이 되지 않게.
    fileprivate func v5O2Cell(label: String, unit: String, value: String, valueColor: Color,
                              a11yLabel: String, modelRangeMarker: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: V5OxygenColumn.labelValueSpacing) {
            HStack(alignment: .firstTextBaseline, spacing: V5OxygenColumn.labelUnitSpacing) {
                Text(label)
                    .font(.system(size: V5OxygenColumn.labelSize, weight: .heavy))
                    .foregroundColor(DiveColors.v5ReferenceBlue)
                    .lineLimit(1)
                    .fixedSize()
                Text(unit)
                    .font(.system(size: V5OxygenColumn.labelSize, weight: .medium))
                    .foregroundColor(DiveColors.v5LabelGray)
                    .lineLimit(1)
                    .fixedSize()
                // v2.2 (cns 레인, 오너 결정 §3): ppO₂가 CNS 모델 범위(1.6 bar)를 넘은 다이브 — 그 구간 CNS는 1.6 bar 줄의 속도로만
                //   셌다(하한). 빨강은 상태 술어(이 다이브에 초과가 있었다) 뒤에서만. 폭은 OxygenExposureDisplayTests가 실측한다.
                if modelRangeMarker {
                    Image(systemName: V5OxygenColumn.modelRangeMarkerSymbol)
                        .font(.system(size: V5OxygenColumn.modelRangeMarkerSize, weight: .bold))
                        .foregroundColor(DiveColors.v5AccentRed)
                        .fixedSize()
                }
            }
            Text(value)
                .font(.system(size: V5OxygenColumn.valueSize, weight: .regular))
                .foregroundColor(valueColor)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.leading, V5OxygenColumn.leadingPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(a11yLabel))
        .accessibilityValue(Text(V5OxygenColumn.accessibilityValue(value: value, unit: unit, modelRangeMarker: modelRangeMarker)))
    }

    /// 시안 밴드 구분선 — 좌우 여백 12pt.
    fileprivate func v5RefHLine(y: CGFloat) -> some View {
        Rectangle()
            .fill(DiveColors.v5ReferenceRule)
            .frame(width: 181, height: 0.7)
            .position(x: 102.5, y: y)
    }

    /// 시안 계기 셀 — 라벨(+단위) 위, 값 아래, 좌측 정렬. 히어로의 v5ReferenceMetric과 같은 규칙.
    fileprivate func v5RefCell(label: String, unit: String?, value: String,
                               labelColor: Color, valueColor: Color,
                               valueSize: CGFloat = 30,
                               valueWeight: Font.Weight = .semibold) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(label)
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundColor(labelColor)
                    .lineLimit(1)
                if let unit {
                    Text(unit)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(DiveColors.v5LabelGray)
                }
                Spacer(minLength: 0)
            }
            Text(value)
                .font(.system(size: valueSize, weight: valueWeight))   // v1.1.7: 기본 SF
                .foregroundColor(valueColor)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .padding(.leading, 6)
        .padding(.trailing, 6)
        .padding(.top, 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(unit.map { "\(value) \($0)" } ?? value))
    }

    // MARK: - Helpers



    /// v1.1.7 (2026-09, 감사): 종전 `liveHeading`(= compassManager.heading을 30fps로 읽던 계산 프로퍼티)
    ///   대신 상위가 주입하는 `heading`을 쓴다. ScubaMainScreenV2는 더 이상 CompassManager를 관찰하지
    ///   않는다 — 다이빙 중 초당 30회 화면 전체가 무효화됐기 때문이다(V5CompassCardContent 주석 참조).
    ///   이 스와이프 카드를 크라운 회전에 되살린다면, 관찰은 그 카드가 직접 갖게 할 것.
    var v5ReferenceCompassHeading: Double {
        let live = compassManager.isAvailable ? compassManager.heading : heading
        let normalized = (live.truncatingRemainder(dividingBy: 360) + 360)
            .truncatingRemainder(dividingBy: 360)
        return normalized < 0.5 ? 0 : normalized
    }

    /// 탱크 잔량 추정 — Phase v5.1에서 actual SAC 측정 예정
    var v5TankRemainingFraction: Double {
        return 1.0
    }

    var v5TankAccent: Color {
        let frac = v5TankRemainingFraction
        if frac < 0.25 { return DiveColors.v5AccentRed }
        if frac < 0.50 { return DiveColors.v5AccentOrange }
        return DiveColors.v5AccentGreen
    }
}



// MARK: - 2.2 (오너 결정 §2): 가스·탱크 페이지 판독부 라벨 줄

/// 판독부 라벨 줄(x 12~148, 136pt)의 조판 — GTR일 때 `EST` + 로컬라이즈 라벨 + `min`이 축소 없이 한 줄에 든다.
///   V5TankReadoutTests가 이 값으로 14개 로케일을 워치 UIFont로 잰다(em 근사 금지).
nonisolated enum V5TankReadout {
    /// 추정 코드 — 이 페이지의 START·EST·GAS·RESERVE와 같은 비로컬라이즈 다이브 코드.
    static let estimateCode = "EST"
    static let labelSize: CGFloat = 11.5
    static let unitSize: CGFloat = 9
    static let spacing: CGFloat = 3
    /// 라벨 줄 폭 — 시스템 시계(x ≥ 150)와 산소 노출 칸의 세로 헤어라인(x 149.5) 왼쪽.
    static let width: CGFloat = 136
    /// 알람 원인 칩이 원래 들어가야 하는 폭 — 히어로 판독부 라벨 줄(`.frame(width: 102, …)`, x 46~148). 칩 뒤에 `EST`를 붙여도
    ///   칩에 이만큼은 남아야 한다(lane watchui 리뷰 minor). GasPageEstimateTests가 히어로 소스의 값과 대조한다.
    static let heroChipRowWidth: CGFloat = 102
}

// MARK: - v2.2 (lane B): 가스·탱크 페이지의 산소 노출 칸 기하

/// 205×251pt 캔버스 좌표. 판독부(x 12~148)의 오른쪽 빈 칸 — 시스템 시계 글자 **아래**에서 시작하고
/// 밴드 헤어라인(y 101) 위에서 끝난다. OxygenExposureDisplayTests가 이 값으로 폭·위치를 실측한다.
///
/// 2.2 (2026-09-28, 스토어 캡처 중 발견): 칸을 y 30 → 34로 내렸다. 종전 주석은 시계를 'x 150~193 · y 8~28'로 적었지만
///   실제 시계 글자는 울트라 1·2에서 화면 y 33.5, 울트라 3·4에서 34.5(캔버스 33.7)까지 내려온다(WatchSystemClockZone —
///   캡처 실측). 그래서 'CNS' 라벨의 윗부분이 시계 숫자 밑에 붙어 그려졌다(두 화면 모두 잉크가 1pt 겹쳤다). 칸 두 개가
///   y 34~100에 들어가도록 라벨과 값 줄 사이만 2pt 좁혔다 — 글자 크기·굵기·색은 그대로다(값은 여전히 20pt, 축소 없음).
///   OTU 값의 위치는 종전과 같고(y ≈ 81), CNS 라벨이 4pt, CNS 값과 OTU 라벨이 2pt 내려갔다.
nonisolated enum V5OxygenColumn {
    static let cnsLabel = "CNS"
    static let otuLabel = "OTU"
    /// OTU는 최근 24시간 합계다(아이폰 로그의 OTU는 그 다이브 한 번 몫) — 단위 자리에서 창을 밝힌다.
    static let otuUnit = "24h"
    static let minX: CGFloat = 151
    static let width: CGFloat = 45
    static var centerX: CGFloat { minX + width / 2 }
    /// 첫 칸(CNS)의 위끝. CNS 라벨 줄의 잉크 윗끝이 실측 시계 글자 바닥보다 `WatchSystemClockZone.minimumClearance`(1.5pt)
    ///   이상 아래에 오게 한다 — 두 화면 모두, 모델 범위 표시(심볼 상자)가 붙은 줄까지(OxygenExposureDisplayTests가 워치 UIFont
    ///   메트릭으로 잰다: 표시 없는 줄 ≈2.8~3.0pt, 표시가 붙은 줄 ≈1.9~2.1pt). 2.2 (lane B)의 30은 문서의 시계 바닥(y 28)을
    ///   믿은 값이라 실제 시계와 겹쳤다. 33.5는 표시가 붙은 줄이 울트라 3·4에서 1.4pt라 모자랐다.
    static let topY: CGFloat = 34
    /// 칸 높이 — 9pt 라벨 줄(≈10.7) + 라벨·값 간격(−2) + 20pt 값 줄(≈23.9) ≈ 32.6pt가 배율 1로 들어간다
    ///   (프레임이 내용보다 작으면 겹친다 — 값은 축소하지 않는다). 두 칸 = y 34~100, 밴드 헤어라인(y 101) 위.
    static let cellHeight: CGFloat = 33
    /// 라벨 줄과 값 줄 사이. 음수는 두 줄의 **빈** 줄상자만 겹친다 — 라벨(CNS %·OTU 24h)에는 디센더가 없고(≈2.2pt 빈 자리),
    ///   20pt 값 줄은 숫자 위에 ≈5.4pt 빈 자리가 있어, 라벨 잉크 아래끝과 숫자 윗끝 사이는 여전히 ≈5.5pt다(테스트가 잰다).
    ///   그 결과 한 칸 안(라벨→값)이 칸 사이(CNS 값→OTU 라벨)보다 가까워 라벨이 자기 값에 묶여 읽힌다.
    static let labelValueSpacing: CGFloat = -2
    static var cnsCenterY: CGFloat { topY + cellHeight / 2 }
    static var otuCenterY: CGFloat { topY + cellHeight * 1.5 }
    static var bottomY: CGFloat { topY + cellHeight * 2 }
    static let leadingPadding: CGFloat = 4
    static let labelSize: CGFloat = 9
    static let valueSize: CGFloat = 20
    static let labelUnitSpacing: CGFloat = 2
    /// 판독부와 가르는 세로 헤어라인 — 알람 칩 줄(y ≈ 23~37) 아래에서 시작한다.
    static let ruleX: CGFloat = 149.5
    static let ruleHeight: CGFloat = 58
    static let ruleCenterY: CGFloat = 70
    /// v2.2 (cns 레인): 모델 범위 초과 표시(CNS 라벨 줄 끝). 글자가 아니라 기호라 8pt 글자 하한과 무관하지만 라벨과 같은 줄에 맞춘다.
    static let modelRangeMarkerSymbol = "exclamationmark.triangle.fill"
    static let modelRangeMarkerSize: CGFloat = 8

    /// VoiceOver 값 — '—'(데이터 부족)와 모델 범위 초과는 말로 풀어 준다.
    static func accessibilityValue(value: String, unit: String, modelRangeMarker: Bool) -> String {
        var text: String
        if value == OxygenExposureDisplay.insufficientDataText {
            text = "a11y.o2_insufficient_data".localized
        } else if unit == "%" && value != "--" {
            text = "\(value)%"
        } else {
            text = value
        }
        if modelRangeMarker { text += ", " + "a11y.o2_model_range_exceeded".localized }
        return text
    }
}

// MARK: - V5 Compass + Depth Page (크라운 페이지 1 — 시안의 원형 계기)

/// 시안 두 번째 변형 그대로: 나침반 베젤 링 + 중앙 DEPTH + 하단 NDL | AIR | TTS.
///
/// v1.1.7 (2026-09, 오너 결정): 종전에는 이 자리에 270° **수심** 다이얼을 두고 나침반을 별도
/// 페이지로 뒀는데, 시안의 원형 계기를 확대해 보니 바깥 링이 방위 베젤이고 안쪽 밝은 창이
/// 히어로 레일과 같은 '현재 값 주변' 표시였다 — 즉 이 원형 페이지 자체가 나침반이다.
/// 두 장으로 나뉘어 있던 원형 페이지를 한 장으로 합쳤다.
///
/// **여기서만** CompassManager를 관찰한다. 30fps 갱신이 다른 페이지를 다시 그리지 않도록.
struct V5CompassDepthPage: View {
    @ObservedObject var compassManager: CompassManager
    /// 나침반 하드웨어를 못 쓸 때 상위가 주입하는 heading.
    let fallbackHeading: Double
    let depthText: String
    let depthUnit: String
    let ndlText: String
    let ndlColor: Color
    /// v2.1 (2026-09-22, 전체 점검): VoiceOver 값은 호출부(ScubaMainScreenV2.v5NdlA11yValue / v5TTSA11yValue)가 만든다.
    ///   종전 `ndlIsUnlimited: Bool` + 여기서 합성한 "\(ndlText) min"은 수심 파생값이 무효일 때 화면은 '--'인데
    ///   '무제한'(또는 '-- min')을 읽었다. 판정을 한 곳에 둬 페이지 1·2·3이 같은 말을 하게 한다.
    let ndlA11yValue: Text
    let ttsText: String
    let ttsA11yValue: Text
    let gasText: String
    /// v1.1.7 (2026-09, 감사): 알람 상태. 이 페이지는 다이버가 헤딩을 잡고 **오래 머무는** 페이지인데
    ///   종전에는 수심을 흰색으로 하드코딩해, 임계 알람이 떠도 화면이 20 m일 때와 똑같았다.
    ///   V5 경로에서는 상단 배너도 꺼져 있어(DiveMainView) 햅틱 말고는 신호가 없었다.
    let alarmLevelRaw: Int
    let alarmFlashing: Bool
    /// v2.0.1 (감사 3라운드 · 오너 결정 #1): 알람 원인 칩 — 헤딩을 잡고 오래 머무는 페이지라 SENSOR DELAY/LOST도 여기서 보여야 한다.
    var alarmCauseCode: String? = nil
    var alarmCauseIcon: String? = nil
    var alarmCauseColor: Color = DiveColors.v5AccentOrange
    /// TTS 값 색 — 시안의 옅은 파랑. 수심 상실 래치(DecoReadingsValidity)면 호출부가 중립 회색을 넘긴다.
    var ttsColor: Color = DiveColors.v5ReferenceBlueLight

    private var liveHeading: Double {
        let raw = compassManager.isAvailable ? compassManager.heading : fallbackHeading
        return (raw.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
    }
    /// v2.0 (감사): 하드웨어 가용성(isAvailable)이 아니라 **지금 이 방위를 믿어도 되는가**.
    private var headingIsValid: Bool { compassManager.isAvailable && compassManager.isHeadingValid }
    private var degrees: Int { (Int(liveHeading.rounded()) % 360 + 360) % 360 }
    private var cardinal: String { V5CompassCardContent.cardinal(liveHeading) }

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / 205, geo.size.height / 251)
            let fittedW = 205 * scale
            let fittedH = 251 * scale

            ZStack(alignment: .topLeading) {
                Color.black
                ZStack(alignment: .topLeading) {
                    Color.black

                    // v2.0.1: 알람 원인 칩 — 링 위(y < 31) 좌측 상태 자리, 시스템 시계 왼쪽.
                    if let code = alarmCauseCode {
                        V5AlarmCauseChip(code: code, icon: alarmCauseIcon, color: alarmCauseColor)
                            .frame(width: 136, alignment: .leading)
                            .position(x: 80, y: 16)   // x 12~148 · y ≈ 9~23
                    }

                    // ── 방위 판독부 — 링 상단 인덱스가 가리키는 값을 숫자로도 준다.
                    //    x는 중앙 정렬이라 시스템 시계(x≥150)와 겹치지 않는다.
                    // ── 원형 계기 ──
                    // v1.1.7 (2026-09, 감사): 링을 시안 위치로 올렸다(중심 132→115). 상단에 방위 판독부를
                    //   따로 두느라 링이 17pt 내려가면서 하단 NDL/TTS 라벨이 페이지 점과 1~3pt까지 붙었다.
                    //   방위 숫자는 아래 3분할의 가운데 슬롯이 받는다 — 그 자리의 AIR는 페이지 0·3·4에도
                    //   있고 다이빙 중 바뀌지 않는 값이라, 나침반 페이지에서는 방위가 그 자리에 더 어울린다.
                    // v2.0 (감사): 방위가 무효면 링도 흐리게 — 판독부만 --°로 두면 베젤이 같은 거짓말을 한다.
                    V5CompassDepthDial(heading: liveHeading, isValid: headingIsValid)
                        .frame(width: 168, height: 168)
                        .position(x: 102.5, y: 115)   // y 31~199

                    // ── 링 중앙: DEPTH / 큰 숫자 / 단위 (시안 그대로) ──
                    VStack(spacing: -2) {
                        Text("DEPTH")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundColor(DiveColors.v5ReferenceBlue)
                            .kerning(0.4)
                        depthNumeral
                        Text(depthUnit)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(DiveColors.v5LabelGray)
                    }
                    .frame(width: 92, height: 84)
                    .position(x: 102.5, y: 115)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("a11y.current_depth".localized))
                    .accessibilityValue(Text("\(depthText) \(depthUnit)"))

                    // ── 하단 3열: NDL | AIR | TTS (시안 그대로, 값 위 라벨 아래) ──
                    HStack(spacing: 0) {
                        dialStat(value: ndlText, label: "NDL", color: DiveColors.v5ReferenceGreen,
                                 valueColor: ndlColor)
                            .accessibilityLabel(Text("a11y.ndl".localized))
                            .accessibilityValue(ndlA11yValue)
                        // 가운데 슬롯 = 방위 판독부(시안의 AIR 자리)
                        // v2.0 (2026-09, 전체 감사 2라운드): 방위가 무효면 숫자를 짓지 않는다.
                        //   권한 거부 시 heading은 초기값 0.0이라 "000° N"이 정밀 방위처럼 보였고,
                        //   CoreLocation이 headingAccuracy < 0으로 무효 표시한 값도 그대로 흰색으로 찍혔다.
                        //   이 화면은 다이버가 방위를 잡고 **오래 머무는** 페이지다.
                        VStack(spacing: -1) {
                            Text(headingIsValid ? String(format: "%03d°", degrees) : "--°")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundColor(headingIsValid ? .white : DiveColors.v5LabelGray)
                                .monospacedDigit()
                                .lineLimit(1)
                            Text(headingIsValid ? cardinal : "")
                                .font(.system(size: 9, weight: .heavy))
                                .foregroundColor(DiveColors.v5ReferenceBlue)
                                .kerning(0.4)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text("label.compass".localized))
                        .accessibilityValue(headingIsValid
                                            ? Text("\(degrees)°, \(cardinal)")
                                            : Text("compass.unavailable".localized))
                        dialStat(value: ttsText, label: "TTS", color: DiveColors.v5ReferenceBlue,
                                 valueColor: ttsColor)
                            .accessibilityLabel(Text("TTS"))
                            .accessibilityValue(ttsA11yValue)
                    }
                    // v1.1.7 (2026-09, 픽셀 검증): y 222(=202~242)에서는 9pt 라벨이 페이지 점 밴드
                    //   (y 240~248)에 110px 겹쳤다. 198~236으로 올려 점과 4pt 여유를 둔다.
                    //   링은 중심 115·지름 168이라 실제 잉크가 y≈192에서 끝나므로 위쪽도 안 부딪힌다.
                    .frame(width: 190, height: 38)
                    .position(x: 102.5, y: 217)   // y 198~236
                }
                .frame(width: 205, height: 251)
                .scaleEffect(scale, anchor: .topLeading)
                .offset(x: (geo.size.width - fittedW) / 2, y: (geo.size.height - fittedH) / 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// 중앙 수심 숫자 — 페이지 0·2와 같은 알람 색/깜빡임 규칙.
    @ViewBuilder
    private var depthNumeral: some View {
        let text = Text(depthText)
            .font(.system(size: 44, weight: .semibold))   // v1.1.7: heavy rounded → semibold 기본 SF
            .foregroundColor(alarmColor)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.55)
        if alarmFlashing {
            TimelineView(.animation(minimumInterval: 1.0 / 12.0)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                // 페이지 0과 동일 진폭 — 저점에서도 대형 텍스트 최소 대비(3:1) 위.
                text.opacity(0.86 + sin(t * 2 * .pi * 1.6) * 0.14)
            }
        } else {
            text
        }
    }
    private var alarmColor: Color {
        switch alarmLevelRaw {
        case 2: return DiveColors.v5AccentRed
        case 1: return DiveColors.v5AccentOrange
        default: return .white
        }
    }

    private func dialStat(value: String, label: String, color: Color, valueColor: Color) -> some View {
        VStack(spacing: -1) {
            Text(value)
                .font(.system(size: 22, weight: .semibold))   // v1.1.7: 기본 SF
                .foregroundColor(valueColor)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.system(size: 9, weight: .heavy))
                .foregroundColor(color)
                .kerning(0.4)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
    }
}

#endif
