//
//  VNextDiveScreen.swift
//  watch Watch App
//
//  Phase 4 (Pressure Slate): VNext 다이브 렌더러 — 제안서 §D-3~D-6, 데이터 계약 §F-4.
//  렌더 전용 — tick1s·엔진·알람·워터락 로직 비접촉. 모든 값은 DiveMainView가
//  PresentationThrottle/기존 computed에서 그대로 주입한다(이 파일에서 계산 금지).
//  UIRenewal.phase4WatchRenderer OFF(Release·-uirLegacy)면 어디서도 생성되지 않는다.
//
//  위계(§D-3): Depth > NDL/DECO > Ascent > Time·MAX·temp·gas.
//  단일 의미 색: red=critical, amber=caution/stop, green=clear, cyan=current.
//  DECO 중 "DO NOT SURFACE" 상시(§D-5). no-deco면 TTS 숨김. AOD는 전용 축약 레이아웃(§D-8).
//  NDL/DECO/TTS/CEIL/GTR/DO NOT SURFACE 는 상용 다이브 컴퓨터가 실제로 인쇄하는 토큰이라 영문 고정.
//  EST/VERIFY SPG는 상용 제품에 없는 자체 문구라 이 근거가 그대로 서지 않는다(14로케일 중 7곳의
//  번역자가 낭독 문자열의 'SPG'를 자국어 압력계 명사로 옮겼다). 그럼에도 영문 고정을 유지하는 이유는
//  계기 행의 폭 예산이 로케일 불변이어야 하기 때문이며(번역으로 길어지면 접힘이 재발), 낭독
//  (a11y.vnext.gas_format)이 14로케일 전부에서 두 명제를 모국어로 전달한다. — v1.1.7 (2026-09 감사)
//  v1.1.7: 잔여 가스 시간 라벨은 GAS → GTR. 배포 렌더러 V5에서 "GAS"는 가스 혼합(AIR/EAN32,
//  ScubaMainScreenV2.swift:304)이라 3-렌더러 병행 기간에 같은 라벨이 두 의미를 가졌다.
//  GTR은 제안서 L150이 이 지표를 부르는 이름("TANK GTR")이자 업계 통용 약어다.
//
//  레이아웃 주의: DiveMainView가 ZStack 전체에 .ignoresSafeArea()를 걸어 이 뷰는 풀블리드로
//  그려진다 — ① 우상단은 시스템 시계 영역(UI 배치 금지, DiveMainView 설계 원칙 4)이라
//  센서 신선도 칩은 히어로 수심 행 하단-트레일링에 둔다. ② 곡면 모서리 클리핑 방지를 위해
//  트레일링·하단 인셋을 뷰 내부에서 직접 확보한다(2026-07 레이아웃 결함 수정).
//

import SwiftUI
import WatchKit

// MARK: - 실화면 높이 기반 단계 스케일 (P2 §6 — 특정 기기 하드코딩 금지, 높이 임계 단계)

enum WatchLayoutScale {
    /// 실제 화면 높이(pt): 40mm≈197 · 41mm≈215 · 42mm≈219 · 44mm≈224 · 45mm≈242 · 46mm≈246 · 49mm≈251
    static var screenHeight: CGFloat { WKInterfaceDevice.current().screenBounds.height }
    /// 소형(≲41mm): 장식·보조부터 축소, 안전 핵심 데이터 가독 우선(§6 원칙 2·6).
    static var isCompact: Bool { screenHeight < 220 }
    /// 대형(46/49mm≥245pt): 소형 기준 폰트를 그대로 쓰면 중단이 텅 비어 보임 —
    /// 위계 유지한 채 핵심 계기(수심·NDL·정보행)만 한 단계 키운다.
    static var isLarge: Bool { screenHeight >= 245 }
}

// MARK: - Safety Edge + Alarm Banner (§D 공통, 2026-07-25 오너 지시로 분리)
//
// 상단 풀블리드 스트립에 알람 텍스트를 넣으면 우상단 시계·곡면 컷과 충돌해 잘린다(실기기
// 목업 검증). → 상단은 텍스트 없는 '엣지 라인'(색 신호만), 읽는 표면은 본문 유휴 밴드
// (수심 히어로 ↔ NDL 사이)의 중앙 정렬 배너가 담당한다.

/// 상단 안전 엣지 — 알람 없음: 2pt 침묵 레일 / 알람: 3pt 알람색 라인(텍스트 없음, 정적).
struct SafetyEdgeLine: View {
    let banner: AlarmBannerState

    private var alarmActive: Bool { banner.level == .critical || banner.level == .warning }

    var body: some View {
        Rectangle()
            .fill(alarmActive
                  ? (banner.level == .critical ? SlateColors.critical : SlateColors.caution)
                  : SlateColors.textDim.opacity(0.35))
            .frame(height: alarmActive ? 3 : 2)
            // 알람 중엔 본문 AlarmBannerView가 낭독 — 엣지 라인은 중복 낭독 방지.
            .accessibilityHidden(alarmActive)
            .accessibilityLabel(Text("a11y.vnext.status_ok".localized))
    }
}

/// 본문 밴드 알람 배너 — 색+아이콘+라벨, 중앙 정렬 라운드 스트립.
/// 깜빡임: isFlashing(critical 미인지)일 때만 TimelineView 0.5s 교대 구동 —
/// 정적 삼항식은 값이 안 바뀌어 no-op가 되는 v1.1.4 문서화 버그 패턴(DiveMainView
/// flashOpacity 참조)의 재발이라 실구동으로 교정. Reduce Motion·AOD는 정적 풀 불투명.
struct AlarmBannerView: View {
    let banner: AlarmBannerState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var isAOD

    private var flashingEnabled: Bool { banner.isFlashing && !reduceMotion && !isAOD }

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.5, paused: !flashingEnabled)) { timeline in
            let on = !flashingEnabled
                || Int(timeline.date.timeIntervalSinceReferenceDate * 2) % 2 == 0
            HStack(spacing: 5) {
                Image(systemName: banner.level == .critical ? "exclamationmark.octagon.fill"
                                                            : "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .black))
                Text(banner.message)
                    .font(.system(size: 12, weight: .black))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundColor(.black)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: SlateRadius.control)
                    .fill(banner.level == .critical ? SlateColors.critical : SlateColors.caution)
            )
            .opacity(on ? 1.0 : 0.4)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(banner.message))
        // P2: critical 알람은 수심(100)보다 먼저 낭독. warning도 계기 정보(70~90)보다
        // 먼저 들려야 한다(감사 확정 결함 — 종전 50은 GAS·TEMP보다 뒤였음).
        .accessibilitySortPriority(banner.level == .critical ? 110 : 97)
    }
}

// MARK: - Depth Rail (§D-3 시그니처)

/// 세로 수심 레일 — surface datum·눈금·3–6m 안전정지 밴드·현재 커서·MAX 마커·DECO ceiling 마커.
struct DepthRailView: View {
    let currentDepth: Double
    let maxDepth: Double
    let ceiling: Double        // 0 = 없음
    let decoRequired: Bool

    /// 46/49mm 대형: 시그니처 레일도 한 단계 확대(마크 폭·커서 — 좌측 앵커 불변).
    private var large: Bool { WatchLayoutScale.isLarge }

    private var scaleMax: Double {
        max(40, (maxDepth / 10).rounded(.up) * 10)
    }

    private func y(_ depth: Double, _ h: CGFloat) -> CGFloat {
        h * CGFloat(min(max(depth, 0), scaleMax) / scaleMax)
    }

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            ZStack(alignment: .topLeading) {
                // 트랙
                Rectangle()
                    .fill(SlateColors.textDim.opacity(0.25))
                    .frame(width: 1)
                    .offset(x: 11)

                // Surface datum (0m)
                Rectangle()
                    .fill(SlateColors.text)
                    .frame(width: large ? 17 : 14, height: 1.5)
                    .offset(x: 4)

                // 3–6m 안전정지 밴드
                Rectangle()
                    .fill(SlateColors.caution.opacity(SlateColors.railBandOpacity))
                    .frame(width: large ? 12 : 10, height: max(2, y(6, h) - y(3, h)))
                    .offset(x: 6, y: y(3, h))

                // 10m 간격 눈금
                ForEach(Array(stride(from: 10.0, through: scaleMax, by: 10.0)), id: \.self) { d in
                    Rectangle()
                        .fill(SlateColors.textDim.opacity(0.6))
                        .frame(width: large ? 8 : 7, height: 1)
                        .offset(x: 8, y: y(d, h))
                }

                // MAX 마커 (dim)
                if maxDepth > 0.5 {
                    Rectangle()
                        .fill(SlateColors.textDim)
                        .frame(width: large ? 12 : 10, height: 1.5)
                        .offset(x: 6, y: y(maxDepth, h))
                }

                // DECO ceiling 마커 — critical
                if decoRequired && ceiling > 0.1 {
                    Rectangle()
                        .fill(SlateColors.critical)
                        .frame(width: large ? 17 : 14, height: 2)
                        .offset(x: 4, y: y(ceiling, h))
                }

                // 현재 수심 커서 — current cyan
                HStack(spacing: 0) {
                    Circle()
                        .fill(SlateColors.current)
                        .frame(width: large ? 6 : 5, height: large ? 6 : 5)
                    Rectangle()
                        .fill(SlateColors.current)
                        .frame(width: large ? 11 : 9, height: 1.5)
                }
                .offset(x: 3, y: y(currentDepth, h) - (large ? 3 : 2.5))
            }
        }
        .frame(width: large ? 26 : 22)
        .accessibilityHidden(true)   // 수치는 본문 텍스트가 전달
    }
}

// MARK: - VNext Dive Screen

struct VNextDiveScreen: View {
    @ObservedObject var vm: DiveViewModel

    // DiveMainView 기존 computed 주입 (F-4 — 렌더 전용)
    let depthSymbol: String
    let maxDepthText: String
    let currentDepthMeters: Double
    let maxDepthMeters: Double
    let diveTimeText: String
    let tempText: String
    let displayedNDL: Int          // 99+ = ∞
    let decoRequired: Bool
    /// P1-3: STOP = 첫 감압 정지 수심(firstStopDepth), CEIL = 연속 ceiling — 별개 값으로 구분 표시.
    let firstStopDepthText: String // 표시용, 단위 변환 완료
    let ceilingText: String        // 연속 ceiling(vm.ceiling), 단위 변환 완료
    /// P1-3: V5와 동일 표시 계산(감압 총량 + 마지막 3m→수면 이동) — DiveMainView.displayTTSMinutes 공용.
    let ttsMinutes: Int
    /// P1-3: 사용자 단위 변환 완료 표시 문자열(색 판정은 vm의 m/min 원값 유지 — 임계 불변).
    let ascentDisplayValue: String
    let ascentUnitLabel: String    // "M/MIN" / "FT/MIN"
    let tempUnitLabel: String      // "C" / "F"
    let safetyStopActive: Bool
    let safetyStopRemainingSeconds: Int
    let heartRate: Int
    let gasTimeRemainingMin: Int?  // GTR (nil = 미표시)
    /// v1.1.7 (2026-09 감사): 예비압 이하 추정 여부 — 제안서 F-4가 GTR 소스로 belowReserve를 명시하는데
    ///   주입 계약에서 누락돼 있었다. 그 결과 VNext는 예비 소진(gtr=0)조차 흰색 평문으로 표시했고
    ///   (V5는 같은 상태를 값·라벨·탱크 그래픽 3중 적색으로 신호), 정작 이 행의 유일한 주의색 앰버는
    ///   상태와 무관한 고정 문구에 상시 소모되고 있었다. 계산은 이미 liveGasEstimate에 있으므로
    ///   렌더 전용으로 전달만 한다(GasEstimator 산식 불변).
    let gasBelowReserve: Bool

    @Environment(\.isLuminanceReduced) private var isAOD
    /// §6: 실화면 높이 단계 — 소형 화면 폰트/보조 요소 축소(하드코딩·과축소 금지).
    private var compact: Bool { WatchLayoutScale.isCompact }
    /// 46/49mm 대형 — 핵심 계기 한 단계 확대(중단 공백 완화, 위계 불변).
    private var large: Bool { WatchLayoutScale.isLarge }

    private var ascentMpm: Double { vm.presentation.ascentRateDisplay }

    private var ascentColor: Color {
        let a = abs(ascentMpm)
        if a >= DiveThresholds.ascentColorCriticalMpm { return SlateColors.critical }
        if a >= DiveThresholds.ascentColorWarnMpm { return SlateColors.caution }
        return SlateColors.current
    }

    var body: some View {
        if isAOD {
            aodLayout
        } else {
            liveLayout
        }
    }

    // MARK: 라이브 레이아웃

    private var liveLayout: some View {
        VStack(spacing: 2) {
            SafetyEdgeLine(banner: vm.presentation.alarmBanner)

            HStack(alignment: .top, spacing: 4) {
                DepthRailView(
                    currentDepth: currentDepthMeters,
                    maxDepth: maxDepthMeters,
                    ceiling: vm.ceiling,
                    decoRequired: decoRequired
                )
                // 곡면 모서리 검증(목업 오버레이): surface datum(상단)과 스케일 최심부
                // 커서(하단)가 좌측 곡면 컷에 걸리지 않게 레일만 추가 인셋.
                // (하단 8: 스케일 최심부=현재 수심일 때 커서 도트가 컷 경계에 닿던 여유 보강)
                .padding(.top, 6)
                .padding(.bottom, 8)

                VStack(spacing: large ? 3 : 1) {
                    // ── ① DEPTH (히어로) ──
                    // 라벨 행은 좌측 절반만 사용 — 우상단은 시스템 시계 영역(UI 배치 금지).
                    // 센서 신선도 칩은 라벨 바로 옆(좌상단 시계-프리 존): 칩은 fixedSize로 절대
                    // 잘리지 않고, 수심 숫자는 전폭을 유지해 스케일 하한 0.75 원칙(§6)을 지킨다.
                    HStack(spacing: 3) {
                        // 장식 라벨 — 수심 값 Text가 a11y.vnext.depth_format으로 이미 낭독(중복 방지).
                        Text("DEPTH")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(SlateColors.current)
                            .accessibilityHidden(true)
                        Text(depthSymbol)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(SlateColors.textDim)
                            .accessibilityHidden(true)
                        sensorFreshnessChip
                            .fixedSize()
                            .padding(.leading, 3)
                        Spacer(minLength: 0)
                    }
                    Text(vm.presentation.depthFormatted)
                        .font(.system(size: compact ? 42 : (large ? 64 : 52), weight: .semibold))
                        .monospacedDigit()
                        .foregroundColor(SlateColors.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        // Phase 6 (VoiceOver): 수심 낭독 — critical 알람(110) 다음, 그 외 계기보다 먼저.
                        // P2: 라벨 로케일화(14로케일 키).
                        .accessibilityLabel(Text(String(format: "a11y.vnext.depth_format".localized,
                                                        vm.presentation.depthFormatted, depthSymbol)))
                        .accessibilitySortPriority(100)

                    // 2026-07-25 (오너 지시): 다이브 중 화면은 순수 계기판 — 터치 컨트롤 없음.
                    //   수중엔 시스템 워터락으로 터치가 무력하므로 End 버튼은 삭제(조건 2의 End
                    //   컨트롤 폐기). 종료는 기존 자동 감지 경로(출수/수면/얕은수심 고착 → 확인
                    //   화면)가 전담한다. 남는 세로 공간은 스페이서 2개로 3단 계기 배치:
                    //   상단 수심 히어로 / 중앙 NDL·상승률 / 하단 정보·가스(고정).
                    Spacer(minLength: 0)

                    // 알람 배너 — 히어로/NDL 사이 유휴 밴드(시계·곡면 충돌 없음, 중앙 정렬).
                    if vm.presentation.alarmBanner.level == .critical
                        || vm.presentation.alarmBanner.level == .warning {
                        AlarmBannerView(banner: vm.presentation.alarmBanner)
                            .padding(.bottom, large ? 4 : 2)
                    }

                    // ── ② NDL 또는 DECO ──
                    if decoRequired {
                        decoBlock
                    } else {
                        ndlBlock
                    }

                    // ── ③ Ascent ──
                    ascentRow

                    Spacer(minLength: 0)

                    // ── ④ TIME · MAX · TEMP (정보 — 백색/딤) ──
                    infoRow

                    // GTR (§D-3: ESTIMATED·VERIFY SPG 상시 — 추정을 사실처럼 보이지 않게)
                    if let gtr = gasTimeRemainingMin {
                        gasRow(gtr)
                    }
                }
            }
            // 풀블리드 곡면 모서리 대응: 좌측은 레일이 완충, 우측·하단은 인셋으로 확보
            // (기존 horizontal 4 → TEMP 셀·GAS 행이 모서리에서 잘리던 결함 수정).
            .padding(.leading, 4)
            .padding(.trailing, 10)
            .padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(SlateColors.bg.ignoresSafeArea())
        // 풀블리드를 뷰가 직접 소유 — 호스트(ZStack)의 ignoresSafeArea 전파에 기대면
        // 하단 세이프에어리어만큼 콘텐츠가 떠서 죽은 띠가 생긴다(모서리 인셋은 내부에서 관리).
        .ignoresSafeArea()
    }

    // MARK: 서브블록

    // 감사 확정(2026-07-25): 칩에 a11y 우선순위·로케일 라벨 부재 → 센서 상실이 GAS보다
    // 늦게 낭독되던 결함 수정. 케이스별 부여(.live의 EmptyView에 요소가 생기지 않게
    // @ViewBuilder 결과가 아닌 각 Text에 적용). 표시 텍스트는 계기 관례상 영문 고정.
    @ViewBuilder
    private var sensorFreshnessChip: some View {
        switch vm.presentation.sensorFreshness {
        case .live:
            EmptyView()
        case .delayed(let s):
            Text("STALE \(s)s")
                .font(.system(size: 9, weight: .black))
                .foregroundColor(SlateColors.caution)
                .accessibilityLabel(Text(String(format: "a11y.vnext.sensor_stale".localized, s)))
                .accessibilitySortPriority(98)   // 수심(100) 직후
        case .lost:
            Text("SENSOR LOST")
                .font(.system(size: 9, weight: .black))
                .foregroundColor(.black)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(SlateColors.critical)
                .accessibilityLabel(Text("a11y.vnext.sensor_lost".localized))
                .accessibilitySortPriority(105)  // critical 배너(110) 다음, 수심(100) 이전 —
                                                 // 상실은 수심 값의 신뢰를 무너뜨리므로 먼저 낭독
        }
    }

    private var ndlBlock: some View {
        ndlBlockContent
            .accessibilityElement(children: .combine)
            .accessibilitySortPriority(90)
    }

    private var ndlBlockContent: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text("NDL")
                .font(.system(size: large ? 12 : 11, weight: .semibold))
                .foregroundColor(SlateColors.textDim)
            Text(displayedNDL >= 99 ? "∞" : "\(displayedNDL)")
                .font(.system(size: compact ? 25 : (large ? 38 : 30), weight: .semibold))
                .monospacedDigit()
                .foregroundColor(DiveColors.ndlColor(for: displayedNDL))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if displayedNDL < 99 {
                Text("MIN")
                    .font(.system(size: large ? 11 : 10, weight: .semibold))
                    .foregroundColor(SlateColors.textDim)
            }
            Spacer(minLength: 0)
            // 안전정지 활성 — 밴드 상태 + 카운트다운 (§D-4 축약)
            // P1-3: 방향 아이콘은 현재 수심 기준(얕으면 ↓, 깊으면 ↑, 밴드 안이면 무방향 hold).
            if safetyStopActive {
                HStack(spacing: 2) {
                    Image(systemName: safetyStopDirectionIcon)
                        .font(.system(size: 9, weight: .black))
                    Text(String(format: "%d:%02d", safetyStopRemainingSeconds / 60, safetyStopRemainingSeconds % 60))
                        .font(.system(size: large ? 17 : 15, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .foregroundColor(SlateColors.caution)
            }
        }
    }

    /// P1-3: 안전정지 방향 — 3m보다 얕으면 내려가기(↓), 6m보다 깊으면 올라오기(↑), 밴드 안은 hold(timer).
    private var safetyStopDirectionIcon: String {
        if currentDepthMeters < 3.0 { return "arrow.down.to.line" }
        if currentDepthMeters > 6.0 { return "arrow.up.to.line" }
        return "timer"
    }

    private var decoBlock: some View {
        decoBlockContent
            .accessibilityElement(children: .combine)
            .accessibilitySortPriority(95)
    }

    private var decoBlockContent: some View {
        VStack(spacing: 1) {
            // §D-5: DECO 중 상시 — 색+형태+문구 삼중 신호
            Text("DO NOT SURFACE")
                .font(.system(size: large ? 13 : 12, weight: .black))
                .tracking(1)
                .foregroundColor(.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, large ? 4 : 3)
                .background(SlateColors.critical)
            // P1-3: CEIL(연속 ceiling)과 STOP(첫 정지 수심)을 구분 표시 + V5 동일 TTS.
            // 2026-07-25 (오너 결함 보고): 인라인 라벨 1행은 깊은 ceiling("13.5m")에서
            // "CEIL 13…"으로 잘림 — 감압 수치 잘림 금지. 정보행과 동일한 3분할 셀
            // (라벨 상단/값 하단)로 재구성해 어떤 값 조합에서도 잘리지 않게 한다.
            HStack(spacing: 0) {
                decoCell("CEIL", ceilingText + depthSymbol, SlateColors.critical)
                infoDivider
                decoCell("STOP", firstStopDepthText + depthSymbol, SlateColors.caution)
                infoDivider
                decoCell("TTS·MIN", "\(ttsMinutes)", SlateColors.text)
            }
        }
    }

    private var ascentRow: some View {
        ascentRowContent
            .accessibilityElement(children: .combine)
            .accessibilitySortPriority(80)
    }

    private var ascentRowContent: some View {
        HStack(spacing: 4) {
            Image(systemName: ascentMpm < -0.3 ? "arrow.up" : (ascentMpm > 0.3 ? "arrow.down" : "minus"))
                .font(.system(size: large ? 13 : 11, weight: .black))
                .foregroundColor(ascentColor)
            // P1-3: 표시값은 사용자 단위 변환 완료 문자열(색 판정은 m/min 원값 — 임계 불변).
            Text(ascentDisplayValue)
                .font(.system(size: compact ? 15 : (large ? 21 : 17), weight: .semibold))
                .monospacedDigit()
                .foregroundColor(ascentColor)
            Text(ascentUnitLabel)
                .font(.system(size: large ? 10 : 9, weight: .semibold))
                .foregroundColor(SlateColors.textDim)
            Spacer(minLength: 0)
            if heartRate > 0 && !compact {
                // §D-3: 정상 심박에 위험색 금지 — 중립 표기
                Text("\(heartRate)")
                    .font(.system(size: large ? 16 : 13, weight: .semibold))
                    .monospacedDigit()
                    .foregroundColor(SlateColors.textDim)
                Text("BPM")
                    .font(.system(size: large ? 9 : 8, weight: .semibold))
                    .foregroundColor(SlateColors.textDim.opacity(0.85))   // 대비 보강(소형 텍스트 AA)
            }
        }
    }

    private var infoRow: some View {
        HStack(spacing: 0) {
            infoCell("TIME", diveTimeText)
            infoDivider
            infoCell("MAX", maxDepthText + depthSymbol)
            infoDivider
            infoCell("TEMP", tempText + "°" + tempUnitLabel)   // P1-3: °F/°C 사용자 설정 반영
        }
        .accessibilityElement(children: .combine)
        .accessibilitySortPriority(70)
    }

    private var infoDivider: some View {
        Rectangle()
            .fill(SlateColors.textDim.opacity(0.3))
            .frame(width: 1, height: large ? 28 : 20)
    }

    private func infoCell(_ label: String, _ value: String) -> some View {
        VStack(spacing: large ? 1 : 0) {
            Text(label)
                .font(.system(size: large ? 10 : 8, weight: .semibold))
                .foregroundColor(SlateColors.textDim)
            Text(value)
                .font(.system(size: compact ? 12 : (large ? 18 : 14), weight: .semibold))
                .monospacedDigit()
                .foregroundColor(SlateColors.text)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
    }

    /// DECO 3분할 셀 — infoCell과 동일 구조(라벨 상단/값 하단), 값 색만 시맨틱 지정.
    /// 인라인 라벨 1행 대비 폭 여유가 커서 깊은 ceiling에서도 값이 잘리지 않는다.
    private func decoCell(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(spacing: large ? 1 : 0) {
            Text(label)
                .font(.system(size: large ? 10 : 8, weight: .semibold))
                .foregroundColor(SlateColors.textDim)
            Text(value)
                .font(.system(size: compact ? 14 : (large ? 18 : 16), weight: .semibold))
                .monospacedDigit()
                .foregroundColor(color)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
    }

    /// GTR(가스 잔여 시간) 블록 — 2행 고정.
    ///
    /// v1.1.7 (2026-09 감사) 재설계. 이전 1행 구성의 실측 결함 3가지:
    ///  (1) 줄바꿈: "MIN · EST"·"VERIFY SPG" 두 Text에 lineLimit이 없어, 폭이 모자라면 SwiftUI가
    ///      이들을 먼저 접었다. 3자리 GTR(정상 범위 0~228)에서 필요 폭이 40/41/42/44/46/49mm(Ultra1/2)
    ///      전부에서 가용 폭을 초과해 "VERIFY / SPG"가 두 줄로 접혔다(49mm 실측 캡처로 확인).
    ///      2자리에서도 Ultra1/2 여유가 2pt 남짓이라 '굵은 텍스트' 하나로 넘어가는 상시 임계였다.
    ///      lineLimit(1)만 붙이면 접힘이 말줄임(…)으로 바뀔 뿐이라, 폭 자체를 줄이는 2행 구성으로 간다.
    ///  (2) 이중 헤지·비대칭: 하나의 추정치에 "EST"와 "VERIFY SPG" 두 문구가 서로 다른 색·계층으로
    ///      붙어 있었다. 제안서 L150은 두 표기를 '동일 계층'으로 요구하므로 한 텍스트 원자로 합친다.
    ///  (3) 앰버 오용: SlateColors.caution(#FFB224)은 알람 엣지·안전정지 밴드·DECO STOP과 공유하는
    ///      경고 토큰인데, 앱 내 11개 사용처 중 유일하게 여기서만 '상태와 무관하게 상시' 점등돼
    ///      경고색의 신호 가치를 희석했다(Phase 1이 정보성 MAX 수심의 앰버 상시 점등을 같은 이유로
    ///      중성색 강등한 선례 — DiveMainView.swift:4720-4722). 앰버는 실제 상태(예비압 이하)로 옮긴다.
    ///
    /// 8pt를 쓰지 않는 이유: 8pt는 캡 높이 0.84mm로 마스크 너머 팔 길이에서 약 11 arc-min이다.
    /// 저조도·부유물·노안이 겹치는 실사용에서 사실상 판독되지 않으므로, 헤지를 8pt에만 싣는 것은
    /// '헤지가 있다'는 알리바이에 가깝다. 그래서 '추정' 명제는 '~' 접두로 숫자 계층에 올리고,
    /// 문구는 최소 9/10pt로 키운다. (VoiceOver로 보완된다는 논거는 쓸 수 없다 — 다이브 중에는
    /// 시스템 워터락으로 터치 탐색이 막히고, 이 타깃에 자동 낭독 호출이 0건이다.)
    /// GTR 값 — 추정 표식 "~"는 헤지 톤, 숫자는 값 색.
    /// 같은 폰트 계층(15/18pt)에 머물러 각크기는 유지하면서 '표식'과 '데이터'가 시각적으로 구분된다
    /// (표식이 숫자와 같은 색이면 마이너스 부호나 노이즈로 읽힐 여지가 있다).
    private func gasValueText(_ gtr: Int, valueColor: Color, markerColor: Color) -> Text {
        let s = GasDisplay.valueText(gtr)
        guard s.hasPrefix("~") else {
            // ">99"(클램프) / "--"(계산 불가) — 표식이 없는 형태.
            return Text(s).foregroundColor(valueColor)
        }
        return Text("~").foregroundColor(markerColor)
             + Text(String(s.dropFirst())).foregroundColor(valueColor)
    }

    private func gasRow(_ gtr: Int) -> some View {
        let tagSize: CGFloat = large ? 10 : 9
        let hedgeColor = gasBelowReserve ? SlateColors.caution : SlateColors.text.opacity(0.75)
        return VStack(alignment: .leading, spacing: large ? 1 : 0) {
            HStack(spacing: 4) {
                Text("GTR")
                    .font(.system(size: tagSize, weight: .semibold))
                    .foregroundColor(SlateColors.textDim)
                    .lineLimit(1)
                gasValueText(gtr, valueColor: gasBelowReserve ? SlateColors.caution : SlateColors.text,
                             markerColor: hedgeColor)
                    .font(.system(size: large ? 18 : 15, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text("MIN")
                    .font(.system(size: tagSize, weight: .semibold))
                    .foregroundColor(SlateColors.textDim)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            // 두 명제를 한 줄·한 색으로: EST = 인식론적 지위(측정 아님), VERIFY SPG = 행동 지시.
            // 어느 쪽도 지우지 않는다(§D-3). 예비압 이하일 때만 문구가 바뀌어 색과 함께 상태를
            // 이중으로 알린다 — 색만으로 상태를 구분하지 않는다는 토큰 규칙(SlateTokens.swift:9) 준수.
            // "BELOW RESERVE"는 40/41/44mm에서 폭이 모자라 축소(→7.5pt, 판독 불가)를 유발한다.
            // "RESERVE"만으로도 의미가 서고 전 기기에서 12.7pt 이상 여유가 남는다.
            //
            // ⚠️ 불변식(깨지면 §D-3 위반): 예비압 상태에서는 캡션에서 낱말 "EST"가 빠지므로,
            //   '추정' 명제는 값의 "~" 접두가 단독으로 진다. 이것이 성립하는 이유는
            //   belowReserve ⟹ gtr == 0 이기 때문이다(GasEstimator: remainingBar <= reserveBar일 때
            //   usableL <= 0 → gtr = 0). gtr == 0은 GasDisplay.valueText가 "~0"으로 찍으므로 표식이 남는다.
            //   3토큰 "RESERVE · EST · VERIFY SPG"는 40mm에서 13pt 부족해 넣을 수 없었다.
            //   → GasEstimator가 belowReserve에서 0이 아닌 gtr을 내도록 바뀌면, 그 순간 두 채널이
            //     동시에 사라진다. 그때는 이 캡션을 다시 설계해야 한다(GasDisplayTests가 "~0"을 고정).
            Text(gasBelowReserve ? "RESERVE · VERIFY SPG" : "EST · VERIFY SPG")
                .font(.system(size: tagSize, weight: .heavy))
                .foregroundColor(hedgeColor)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 2)
        .accessibilityElement(children: .combine)
        // 낭독은 클램프하지 않은 실제 값 — 화면의 ">99"와 달리 정확한 분을 읽어준다.
        .accessibilityLabel(Text(String(format: "a11y.vnext.gas_format".localized, gtr)))   // P2: 로케일화
        .accessibilitySortPriority(60)
    }

    // MARK: AOD 전용 레이아웃 (§D-8 — 축약 사본 아님, 초 단위 없음)

    private var aodLayout: some View {
        VStack(spacing: 4) {
            SafetyEdgeLine(banner: vm.presentation.alarmBanner)
            Spacer(minLength: 0)
            // §D-8: AOD는 critical만 — 배너도 본문 밴드(상단 스트립 폐지와 동일 원칙).
            if vm.presentation.alarmBanner.level == .critical {
                AlarmBannerView(banner: vm.presentation.alarmBanner)
                    .padding(.horizontal, 10)
            }
            Text(vm.presentation.depthFormatted)
                .font(.system(size: compact ? 38 : (large ? 52 : 46), weight: .semibold))
                .monospacedDigit()
                .foregroundColor(SlateColors.text.opacity(0.85))
            if decoRequired {
                // P1-3: AOD DECO에도 최소 계기 유지 — CEIL·TTS/STOP·상승률.
                Text("DO NOT SURFACE")
                    .font(.system(size: 11, weight: .black))
                    .foregroundColor(SlateColors.critical)
                HStack(spacing: 5) {
                    Text("CEIL \(ceilingText)\(depthSymbol)")
                        .foregroundColor(SlateColors.critical)
                    Text("STOP \(firstStopDepthText)\(depthSymbol)")
                        .foregroundColor(SlateColors.caution)
                    Text("TTS \(ttsMinutes)MIN")
                        .foregroundColor(SlateColors.text.opacity(0.85))
                }
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                HStack(spacing: 3) {
                    Image(systemName: ascentMpm < -0.3 ? "arrow.up" : (ascentMpm > 0.3 ? "arrow.down" : "minus"))
                        .font(.system(size: 10, weight: .black))
                    Text("\(ascentDisplayValue) \(ascentUnitLabel)")
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                }
                .foregroundColor(ascentColor.opacity(0.9))
            } else {
                HStack(spacing: 3) {
                    Text("NDL")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(SlateColors.textDim)
                    Text(displayedNDL >= 99 ? "∞" : "\(displayedNDL)")
                        .font(.system(size: 22, weight: .semibold))
                        .monospacedDigit()
                        .foregroundColor(DiveColors.ndlColor(for: displayedNDL).opacity(0.85))
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
    }
}
