import SwiftUI
import WatchKit

// MARK: - Scuba Main Screen V2
//
// Apple Watch Ultra 49mm: 205×251pt (2x retina)
// 부모 ZStack .ignoresSafeArea() → 전체 251pt 사용
//
// Layout budget (251pt) — v2.1 (2026-09-22, 전체 점검) 기준. 실제 값은 legacyBody가 정본이다:
//   topPad   16pt  (DIVE MODE를 시계와 동일 위치)
//   Header   16pt  (DIVE MODE + HR, 시계와 같은 행)
//   Depth    90pt  (DEPTH label + 86pt 숫자 + MAX ring 68pt)
//   gap       2pt
//   Ascent   39pt  (ASCENT RATE / NDL — 콘텐츠 34.6pt가 배율 1로 들어가는 최소)
//   gap       4pt  ← 중간↔하단 구분
//   Bottom   70pt  (Crown 페이지) + 페이지 점 9pt
//   Total   246pt (하단 여백 5pt)
//
// Crown Pages (useLegacyLayout 전용 — V5 시안 경로는 아래 pageCount 주석 참조):
//   0: TIME / AVG / TEMP
//   1: BREATHING GAS
//   2: COMPASS
//   3: SYSTEM INFO

// MARK: - Shared Card Style Constants

private let cardBg = Color(.sRGB, red: 0.08, green: 0.08, blue: 0.09)
private let cardRadius: CGFloat = 16
private let cardBorderColor = Color(white: 0.15)
private let labelColor = Color(white: 0.6)
private let dimColor = Color(white: 0.6)
/// 앱 아이콘과 동일한 시안/틸 블루
private let brandCyan = Color(red: 0.20, green: 0.77, blue: 0.82)

struct ScubaMainScreenV2: View {
    // v4.0.7 (May 11): 디버그 모드 시 시뮬레이션 수심 표시 칩 (DiveMainView가 전달)
    var showsDebugChip: Bool = false
    var debugChipText: String? = nil

    let diveModeTitle: String
    let depthFormatted: String
    let maxDepth: Double
    let ascentRateDisplay: Double
    let ndl: Int
    /// v2.0.1 (오너 피드백 2026-09-17): **화면에 찍는 NDL** — 감압 의무가 있으면 0.
    ///   의무가 있다는 것은 지금 수면으로 곧장 올라갈 수 없다는 뜻이고, 그것이 NDL 0의 정의다.
    ///   정상 다이브 경로에서는 DiveMainView.applyDecoResult가 이미 displayedNDL을 0으로 누르지만(decoRequired &&
    ///   isDiving), 그 강제를 거치지 않는 쓰기 경로가 있다 — 타이머 갭 보정 틱(decoRequired·ndl만 갱신), 다이브 종료
    ///   중 창(NDLStabilizer가 99로 리셋, AOD는 계속 이 화면), 잔여 의무가 있는 Ready. 거기서는 'STOP AT 9m' 옆에
    ///   초록 '∞'가 찍혔다. 화면이 불변식을 스스로 지킨다 — 호출부 강제(6176)가 있어도 지우지 말 것.
    ///   (엔진도 의무 판정 > 0.1 m와 NDL 0 판정 > 0.3 m가 비대칭이다 — DecoEngine 주석.)
    ///   표시·색·경고 삼각형·VoiceOver·모든 페이지·레거시 카드가 이 값을 읽는다. 경보 입력(displayedNDL)은 그대로다.
    var shownNdl: Int { decoRequired ? 0 : ndl }
    /// NDL·TTS의 **글자**를 '--'로 그리는가 — 수심 파생값 무효(hold·복구 대기) 또는 수심 상실 래치. NDL·TTS를 찍는 모든 면은 이 하나를 거친다.
    var ndlTtsTextUnavailable: Bool { depthDerivedValuesUnavailable || decoReadingsInvalid }
    /// ASC RATE의 판독을 '--'로 그리는가 — 수심 파생값 무효 또는 속도를 모름.
    var ascentReadoutUnavailable: Bool { depthDerivedValuesUnavailable || ascentRateUnknown }
    /// NDL·TTS 값 색의 무효 중립색 — 수심 상실 래치일 때 초록·파랑·삼각형 대신 쓴다.
    static var invalidDecoValueColor: Color { DiveColors.v5LabelGray }
    let ndlBlinking: Bool
    let diveTime: String
    let avgDepth: Double
    let tempDisplay: Int
    let tankConfig: TankConfig
    let gasEstimate: GasEstimator.Estimate?   // v1.1.x: 예상 잔여 가스(GTR) 표시용 — 다이빙 중만 non-nil(모든 호출부에서 명시 전달)
    let heading: Double
    let gfLow: Double
    let gfHigh: Double
    let isDiving: Bool
    let decoRequired: Bool
    let heartRate: Int
    let batteryLevel: Float
    let batteryIconName: String
    let batteryColor: Color
    let isReadyMode: Bool

    let bottomOverride: AnyView?
    @Binding var bottomPageIndex: Int
    var displayConfig: WatchDisplayConfig = .default

    // v5.0 (2026-05-28): 새 시안용 props — 호출부 호환을 위해 default value.
    /// 게이지/TTS 계산용 raw 수심 (m, 단위 미변환)
    var depthMeters: Double = 0
    /// 첫 감압 정지 수심 (m). 0이면 STOP AT 카드 비움
    var firstStopDepth: Double = 0
    /// 첫 감압 정지 시간 (분)
    var firstStopMinutes: Int = 0
    /// 전체 감압 의무 시간 합계 (분)
    var decoTotalMinutes: Int = 0
    /// 상승률 (m/s, 음수 = 상승). ⚠️ ascentRateDisplay는 **변환 전 원시 m/min**(음수 = 상승)이다 — 호출부가
    ///   vm.presentation.ascentRateDisplay를 그대로 넘기고, 사용자 단위 환산은 표시 직전에 ascentInDisplayUnit이 한다.
    ///   v2.1 (단위 점검): 종전 주석은 '단위 변환된 m/min'이라고 적혀 있었다. 그 말을 믿고 한 번 더 환산하면 이중 변환이다.
    var ascentRateMps: Double = 0
    // 엔진 값이 ~0일 때 화면이 그린 수심의 변화로 속도를 만들어도 되는가. 계단 수심(측정 쌍의 속도)이면 아니다 —
    // 그린 수심은 배달마다 계단으로 움직여, 그 변화가 속도로 읽힌다.
    var localAscentFallbackAllowed: Bool = true
    /// v5 g (2026-05-28): 안전정지 활성 시 page 0 메인 hero의 계기 격자 자리에 v5SafetyStopInlineCard 자동 표시
    var isSafetyStopActive: Bool = false
    /// v2.0 (오너 요청): 아직 정지가 시작되지 않았을 때 STOP AT에 보여 줄 **예정된** 안전정지.
    var plannedSafetyStopDepth: Double = 5.0
    var plannedSafetyStopSeconds: Int = 180
    /// v2.0.1 (감사): 예정된 안전정지를 보여 줄 상태인가 — 요구됨 && 아직 완료 안 됨(= 대기 중).
    ///   종전에는 다이빙 중이면 늘 '5m / 3:00'을 보여, 정지가 무장되기 전(얕은 다이브 초반)에도,
    ///   이미 끝낸 뒤에도 '지금 해야 할 정지'처럼 읽혔다.
    var safetyStopPlanned: Bool = true
    /// v5 j (2026-05-28): 안전정지 남은 시간 (초) — v5SafetyStopInlineCard 카운트다운 표시
    var safetyStopRemainingSeconds: Int = 180
    /// v5 j (2026-05-28): 안전정지 정지 수심 (m)
    var safetyStopDepth: Double = 5.0
    /// v2.1 (2026-09-22, 전체 점검): AlarmEngine 안전정지의 **엔진 잔여 초**(`safetyStop.remainingSeconds` —
    ///   counting·paused일 때만 > 0, 그 외 0). 호출부는 `safetyStopSeconds`를 그대로 넘긴다.
    ///   위의 safetyStopRemainingSeconds는 카드가 떠 있을 때만 이 값이고 그 외에는 감압 안내값이라, 정지가
    ///   **구간 밖에서 멈춘** 동안(6 m 아래로 가라앉음 = paused, 3 m 위로 뜸 = 카운트 동결)의 잔여를 이 화면은
    ///   알 수 없었다 — 그래서 STOP AT이 엔진이 들고 있는 2:10 대신 예정값 회색 '5m / 3:00'을 그렸다.
    ///   판정은 heldSafetyStopSeconds(순수 함수). 기본값 0 = 멈춘 정지 없음(종전 표시 그대로).
    var safetyStopEngineRemainingSeconds: Int = 0
    /// v5 n (2026-05-28): 기존(V4) 디자인 사용 여부 — false면 새 V5 디자인
    var useLegacyLayout: Bool = false
    /// v5 r (2026-05-28): critical/warning alarm 활성 — DEPTH 숫자 색상/깜빡임으로 banner 대체 (V5 NEW 한정)
    var alarmLevelRaw: Int = 0   // 0=none, 1=warning, 2=critical
    /// 수심 신호(ScubaDepthSignal) — 0 지금 값 · 1 낡음(SENSOR DELAY) · 2 끊김(SENSOR LOST). alarmLevelRaw에는 이미 더해져 있다
    ///   (V5·Datum 클래식 숫자색). 플래그를 끈 종전 클래식은 평상시 사용자 수심색을 쓰므로 이 값이 0이 아닐 때만 경보색으로 바꾼다.
    var depthSignalRaw: Int = 0
    var alarmFlashing: Bool = false

    /// v1.1.4 (2026-06): 알람 원인 소형 칩 — MAX 줄 우측(빈 공간)에 표시. 상단 오버레이 칩이 큰 DEPTH
    /// 숫자를 가리던 문제 해결(사용자 요청 "MAX 표시쪽으로 작게"). nil이면 미표시.
    var alarmCauseCode: String? = nil
    var alarmCauseIcon: String? = nil
    var alarmCauseColor: Color = DiveColors.v5AccentOrange
    /// v2.0.1 (감사 3라운드 · 오너 결정 #2): 수심에서 파생된 값이 **지금 유효하지 않은가** — 센서 상실 hold.
    ///   hold 오버레이를 접으면 이 화면이 보이는데, 재부팅 전에 멈춘 NDL·TTS·상승속도·STOP이 유효한 값처럼
    ///   남아 있으면 안 된다. 참이면 그 값들을 '--'로 그린다(수심 문자열은 호출부가 '--'로 넘긴다).
    var depthDerivedValuesUnavailable: Bool = false
    /// 이번 다이브에 수심을 오래 잃어 NDL·TTS가 유효하지 않다(DecoReadingsValidity, 오너 결정 2026-10-09). 참이면 두 값은 '--'를
    ///   중립 회색으로 그린다 — 초록·파랑 값 색, ∞, NDL 경고 삼각형 없이. 센서 상실 hold(위)와 달리 색과 경고 표식도 지운다:
    ///   이 값들은 복귀 뒤에도 틀린 질소 적산에서 나온다. STOP AT·DECO 칩·정지 카드는 엔진이 보고하는 의무(하한)라 그대로 둔다.
    var decoReadingsInvalid: Bool = false
    /// 상승속도를 모른다 — 띄엄띄엄 구간에서 새 측정이 한동안 도착하지 않았다. ASC RATE는 0이 아니라 '--'다(화살표·색·셰브런 없이).
    var ascentRateUnknown: Bool = false
    /// v2.0.1 (감사 3라운드 F059·F080): 수온이 **센서에서 온 값인가**. 거짓이면 수온 칸은 '--'다.
    ///   센서가 없을 때의 값은 바꿀 수 없는 상수 24 °C에서 출발한 추정이라(보정 경로 호출부 0개) 계기에 실측처럼
    ///   찍으면 안 된다. 기본값 true는 기존 호출부 호환용 — 스쿠버 두 호출부는 실제 신선도를 넘긴다.
    var tempIsMeasured: Bool = true
    /// v2.2 (lane B): 가스·탱크 페이지(4)의 산소 노출 — CNS%(잔류 포함)와 최근 24시간 OTU.
    ///   nil = 추적하지 않음 → '--'. 기본값 nil은 미리보기·구 호출부 호환용이다(스쿠버 두 호출부는 실제 값을 넘긴다).
    var oxygenCNSPercent: Double? = nil
    var oxygenOTU24h: Double? = nil
    /// v2.2 (cns 레인, 오너 결정 2026-09-27 §3): 두 값이 **아는 값**인가. 거짓이면 값은 하한일 뿐이라 '—'(데이터 부족)로 그린다 —
    ///   이전 다이브의 데이터가 부족해 잔류를 복원하지 못했다(0으로 가정한 허위 정확도 금지). 색은 하한의 상태로 정한다
    ///   (하한이 80·100 %를 넘었으면 실제도 넘었다). 기본값 true는 미리보기·구 호출부 호환용.
    var oxygenCNSKnown: Bool = true
    var oxygenOTU24hKnown: Bool = true
    /// v2.2 (cns 레인): 이번 다이브에 ppO₂가 CNS 모델 범위(1.6 bar)를 넘었다 — CNS 칸 라벨 줄의 빨간 삼각형(상태 술어).
    var oxygenModelRangeExceeded: Bool = false
    /// v2.2 (cns 레인): '—'의 설명 — 다이브·Ready 밖에서 산소 칸을 탭하면(OxygenExposureDisplay.offersInsufficientDataExplanation).
    ///   알림의 표시도 같은 술어로 게이트된다(v5OffersOxygenExplanation) — Ready·다이브에 들어가면 내려간다.
    @State var oxygenInfoPresented = false

    /// 나침반 관리자.
    ///
    /// v1.1.7 (2026-09, 감사): `@ObservedObject`를 뗐다. CompassManager는 다이빙이 시작되면
    ///   `startUpdating()` → `startDisplayLink()`로 **초당 30회** `heading`을 @Published 갱신한다
    ///   (CompassManager.swift). 이 화면이 관찰자였을 때는 그 30회가 매번 8,000줄짜리 body 전체를
    ///   무효화했다 — 시안 4페이지 중 heading을 읽는 페이지가 하나도 없는데도. 같은 이유로 v1.1.7에서
    ///   10Hz 수심 스트림을 LiveDepthStream으로 뺐고 body 평가가 6.0→2.0/s로 줄었다(CLAUDE.md 참조).
    ///   관찰은 실제로 heading을 그리는 곳(V5CompassCardContent)만 한다.
    let compassManager: CompassManager

    var isDebugMode: Bool = false
    var onDebugTap: (() -> Void)? = nil


    // 단위 설정 (WatchSettingsManager에서 직접 참조) — v5 extension에서 사용
    var unitSettings: AppSettings { WatchSettingsManager.shared.settings }

    // 액센트 색상 (displayConfig에서 파생)
    private var accent: Color { displayConfig.accentColor }

    private let hPad: CGFloat = 8
    // v5 m (2026-05-28): 안전정지 페이지 삭제 (메인 hero inline 카드로 충분).
    // v1.1.7 (2026-09): Crown page = 0 히어로 / 1 나침반 링+중앙 수심 / 2 STOP AT+상승 셰브런 /
    //   3 정보 리스트 / 4 가스·탱크 (총 5장).
    //   0~3은 오너 시안의 MAIN LAYOUT VARIATIONS 4장과 1:1이다 — 시안의 원형 계기는 '수심 다이얼'이
    //   아니라 **나침반 베젤 링 + 중앙 수심**이라는 것이 확대 실측으로 확인됐다(V5CompassDepthDial 주석).
    //   그래서 종전의 270° 수심 다이얼과 별도 나침반 페이지를 한 장으로 합쳤다.
    //   4는 시안에 없지만 오너 요청으로 되살린 기능 페이지 — 같은 시안 언어로 다시 그렸다.
    let pageCount = 5

    /// 지금 활성 레이아웃이 실제로 가진 페이지 수.
    ///
    /// v2.0 (2026-09, 전체 감사 2라운드): pageCount(5)는 V5 시안 5페이지를 위한 값인데
    ///   digitalCrownRotation이 레이아웃과 무관하게 0…4로 걸려 있었다. 레거시(V4) 경로는
    ///   bottomCardContent가 case 0~3만 있고 default가 case 0과 같은 화면이며, 페이지 점도
    ///   ForEach(0..<4)만 그린다. 그래서 5번째 스톱에서는 **0페이지와 같은 내용이 뜨는데
    ///   4개 점 중 어느 것도 켜지지 않아** 다이버가 '어디에 있는지' 알 수 없었다.
    private var activePageCount: Int { useLegacyLayout ? 4 : pageCount }

    // Digital Crown 페이지 전환용
    @State private var crownValue: Double = 0.0

    // v2.0 (2026-09, 사용자 지적): 크라운 포커스를 명시적으로 잡는다.
    //   .focusable(true)만으로는 watchOS가 자동 포커스를 주지만, 다이브 중 오버레이
    //   (센서 상실 hold · 종료 확인 · 감압 위반 · 요약)가 떴다 사라지면 이 화면이
    //   계층에서 빠졌다 돌아오면서 포커스를 잃을 수 있다. 그러면 크라운을 돌려도
    //   페이지가 넘어가지 않고, 워터락 중에는 화면을 탭해 되찾을 수도 없다.
    //   나타날 때마다 포커스를 다시 요청해 그 창을 닫는다.
    @FocusState private var crownFocused: Bool
    @State private var lastSnappedPage: Int = 0
    // v5 p (2026-05-28): Phase 3 layout variation 제거됨 — V5 메인 hero 고정

    // v5 l (2026-05-28): 자체 ascent rate 계산 — 디버그 모드(depthFilter 우회)에서도 화살표 표시
    @State private var v5LocalAscent = V5AscentReadout.LocalRate()  // 자체 계산값 (m/s, 양수=하강)

    /// v4.0.8 (audit fix LOW): accessibilityReduceMotion 환경값 — 모션 민감 사용자 보호.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // v4.0.8 (audit fix M10): 핵심 다이빙 화면 — accessibility size에서도 layout 무너지지 않게
        //   Dynamic Type을 .xLarge에 cap. 작은 Watch 화면(205×251pt)에 86pt 폰트는 large 이상에서
        //   overflow → critical info(depth/NDL) 잘림 위험. accessibility text는 별도로 a11yLabel/Value로 노출 중.
        innerBody
            .dynamicTypeSize(.xSmall ... .xLarge)
    }

    // v5.0 (2026-05-28): 새 시안 메인 다이빙 화면
    //   - 좌측 세로 게이지(V5DepthGaugeBar) + 큰 DEPTH
    //   - NDL / TTS 2-col 그리드 (V5MetricCard)
    //   - STOP AT / ASC RATE 2-col 그리드
    //   - 하단 바: 사용자 선택 3칸(2.2 lane D — 기본 수온 · 경과시간 · 가스, v5ReferenceBottomBar)
    //   - bottomOverride (안전정지/DECO) 는 NDL/TTS 그리드 위에 오버레이
    //   - 기존 helper(headerSection/depthSection/ascentRateCard/bottomCardContent) 는
    //     Phase 4 에서 6장 swipe card 로 재활용 예정 — unused warning 무시.
    @ViewBuilder
    private var innerBody: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // v5 n (2026-05-28): 사용자 선택 — V5 새 디자인 / 기존 V4 디자인
            if useLegacyLayout {
                // 2.3 Datum (오너 결정 2026-09-27 §1.6): 플래그가 켜지면 클래식은 Datum 재도안으로 그린다.
                //   꺼져 있으면 종전 legacyBody 그대로다(§1.10). 값·판정은 두 경로가 같은 접근자를 쓴다(datumClassicBody).
                //   2.2 (추가 결정 5): 판정은 DatumClassicGate 한 곳 — 테마 팔레트·정지 카드 타일·상단 배너와 같은 스위치다.
                if DatumClassicGate.isOn { datumClassicBody } else { legacyBody }
            } else {
                // V5 시안 디자인: 6장 페이지.
                //   0~3은 오너 시안의 "MAIN LAYOUT VARIATIONS" 4장과 1:1 —
                //     0 히어로(레일 + 헤어라인 격자) / 1 원형 수심 다이얼 / 2 STOP AT+셰브런 / 3 정보 리스트.
                //   4는 시안에 없지만 오너 요청으로 되살린 기능 페이지. 옛 카드 디자인을 그대로 쓰지 않고
                //     같은 시안 언어(검정 + 밴드 헤어라인 + 좌측 정렬 계기)로 다시 그렸다.
                //   1페이지만 CompassManager를 관찰한다(V5CompassDepthPage) — 화면 전체가 관찰자면
                //     다이빙 내내 초당 30회 body가 무효화된다.
                Group {
                    switch bottomPageIndex {
                    case 0: v5MainHeroNew              // 메인 — 안전정지/DECO 시 inline 카드 자동 표시
                    case 1: v5CompassDepthPage         // 나침반 베젤 링 + 중앙 수심 (시안 원형 계기)
                    case 2: v5StopChevronPage          // STOP AT + 상승 셰브런
                    case 3: v5InfoScreenReference      // 정보 (리스트)
                    case 4: v5SwipeCardTank            // 가스·탱크(GTR)
                    default: v5MainHeroNew
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // v5 r (2026-05-29): Crown 4페이지 발견성 — 도트 인디케이터(v1.1.7: 하단 중앙)
                // v1.1.7 (2026-09 감사): 전환 시 뜨던 페이지명 토스트 제거. 상단 캡슐이 .padding(.top, 30)로
                //   DEPTH 라벨과 56pt 수심 숫자 위에 1.3초간 겹쳐, 워터락 중 유일하게 동작하는 조작(크라운)을
                //   쓸 때마다 — 실수로 스친 경우에도 — 가장 중요한 숫자를 가렸다. 이 파일 L89-91이 같은
                //   버그(상단 칩이 DEPTH를 가림)를 이미 고친 기록이 있어 재발이었다.
                //   페이지 위치는 우측 도트(v5PageDots)가 이미 상시 표시하므로 정보 손실이 없다.
                .overlay(alignment: .bottom) { v5PageDots }   // v1.1.7: 시안대로 하단 중앙
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusable(true)
        .focused($crownFocused)
        .onAppear {
            crownFocused = true
            // v2.0 (2026-09, 전체 감사 2라운드): **생성 시 크라운 상태를 현재 페이지와 맞춘다.**
            //   crownValue/lastSnappedPage는 이 뷰의 @State인데 페이지 인덱스(bottomPageIndex)는
            //   부모의 @State를 @Binding으로 받는다. 둘을 맞추는 코드는 .onChange(of: bottomPageIndex)
            //   뿐이라 **생성 시 동기화가 없었다.**
            //   AOD 경로와 손목 올림 경로의 이 화면은 바깥 ZStack의 서로 다른 if/else 분기에 있어
            //   SwiftUI 뷰 아이덴티티가 다르다 — 손목을 내렸다 올릴 때마다 인스턴스가 재생성되어
            //   crownValue는 0.0, lastSnappedPage는 0으로 돌아가는데 bottomPageIndex는 부모에 살아 있다.
            //   그 상태에서 크라운을 한 칸 돌리면 현재 페이지와 무관하게 **페이지 1로 점프**했다.
            let clamped = min(max(bottomPageIndex, 0), activePageCount - 1)
            crownValue = Double(clamped)
            lastSnappedPage = clamped
            if clamped != bottomPageIndex { bottomPageIndex = clamped }
        }
        .digitalCrownRotation(
            $crownValue,
            from: 0, through: Double(activePageCount - 1),
            by: 1,
            sensitivity: .low,
            isContinuous: false,
            isHapticFeedbackEnabled: true
        )
        .onChange(of: crownValue) { _, newValue in
            let snapped = min(max(Int(newValue.rounded()), 0), activePageCount - 1)
            if snapped != lastSnappedPage {
                lastSnappedPage = snapped
                if reduceMotion {
                    bottomPageIndex = snapped
                } else {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        bottomPageIndex = snapped
                    }
                }
            }
        }
        .onChange(of: bottomPageIndex) { _, newValue in
            crownValue = Double(newValue)
            lastSnappedPage = newValue
        }
        // v5 l (2026-05-28): depthMeters 변화 추적 → 자체 ascent rate 계산 (디버그 모드 화살표용)
        .onChange(of: depthMeters) { oldValue, newValue in
            // 초기값·비정상 간격 보호와 EMA는 순수 상태(V5AscentReadout.LocalRate)가 한다. 속도를 그릴 수 없는 동안(계단 수심·'--')은 배우지 않는다.
            v5LocalAscent.note(depth: newValue, at: Date(), allowed: localAscentFallbackAllowed && !ascentReadoutUnavailable)
        }
    }

    // MARK: - 2.3 Datum 클래식 (DatumClassicGate → UIRenewal.datumClassic, 오너 결정 2026-09-27 §1.6 · 추가 결정 5)

    /// Datum 클래식 — 판독 문자열은 종전 클래식과 **같은 접근자**(classicAscentValueText · classicAscentSymbol · classicNdlText ·
    ///   classicNdlA11yValue · labelFor/valueFor/unitFor)에서 오고, 그리는 것은 DatumClassicScreen이다.
    ///   사용자 색(액센트·수심)은 읽지 않는다 — 테마·색 선택은 은퇴했다(§1.6, 아이폰 설정도 플래그 뒤에서 숨긴다).
    ///   **MAX 링만은 종전 그대로다(오너 추가 결정 5, 2026-09-28).** 종전 legacyBody.depthSection의 MaxDepthRing 호출과 같은 식 —
    ///   표시 항목(maxRingField) · 링 색(maxRingColor) · 진행률(최대 수심일 때만 maxDepth / 40) · VoiceOver(a11yLabelFor/ValueFor) —
    ///   으로 링을 만든다. 두 호출의 인자는 DatumClassicScreenTests가 문자열로 대조한다(한쪽만 바뀌면 실패).
    ///   수심 숫자는 보드 페이지와 같이 **경보 수준에 반응한다**(2.2 최종 통합, CLAUDE.md 'Every page that prints a depth reacts to
    ///   the alarm level'): 색은 v5DepthAlarmColor(alarmLevelRaw — 경고 주황 · 위험 빨강 · 평상 흰색; 무효 상태는 호출부가 hold 2 ·
    ///   복구 대기 0을 넘기므로 종전 '무효면 v5DepthAlarmColor'와 같은 값), 깜빡임은 alarmFlashing(보드와 같은 0.86 ± 0.14 펄스).
    ///   플래그를 끈 종전 클래식(classicDepthColor · legacyBody)은 그대로다 — 평상시 사용자 색, 경보는 상단 배너.
    ///   상승 속도 색은 종전과 같은 classicAscentColor(상승일 때만 9/12 m/min 문턱).
    ///   **NDL의 상태 신호만 종전과 다르다(오너 비교표 항목):** 종전 클래식은 DiveColors.ndlColor(shownNdl)(< 10 빨강 · < 20 주황,
    ///   수심 한계 초과 반영 없음)에 NDL ≤ 5분 글자 경고(label.ndl_warning/ndl_critical)를 붙였고, Datum 클래식은 보드와 같은
    ///   v5ReferenceNdlColor(위험 우선 · 수심 한계 초과면 NDL ∞·≥ 20분도 주황, 감압 의무면 0의 위험색)와 v5NdlWarningSymbol
    ///   (< 10분 삼각형)을 쓴다. 보드와 같고 더 보수적인 방향이다 — 종전 술어로 되돌리려면 ndlColor·ndlWarningSymbol 입력만 바꾼다.
    private var datumClassicBody: some View {
        let batteryPercent = Int((max(0, min(batteryLevel, 1.0)) * 100).rounded())
        return DatumClassicScreen(
            title: "dive_mode.scuba".localized,
            heartRate: heartRate,
            showsDecoStatus: decoRequired && isDiving,
            showsReadyStatus: isReadyMode && !isDiving,
            isDebugMode: isDebugMode,
            onDebugTap: onDebugTap,
            depthText: depthFormatted,
            depthUnit: unitSettings.depthUnit.symbol,
            depthColor: v5DepthAlarmColor,
            depthFlashing: alarmFlashing,
            alarmCauseCode: alarmCauseCode,
            alarmCauseIcon: alarmCauseIcon,
            alarmCauseColor: alarmCauseColor,
            ring: DatumClassicRing(label: labelFor(displayConfig.maxRingField),
                                   value: valueFor(displayConfig.maxRingField),
                                   progress: displayConfig.maxRingField == .maxDepth ? maxDepth / 40.0 : 0,
                                   color: displayConfig.maxRingColor,
                                   a11yLabel: a11yLabelFor(displayConfig.maxRingField),
                                   a11yValue: a11yValueFor(displayConfig.maxRingField)),
            ascentText: classicAscentValueText,
            ascentUnit: "\(unitSettings.depthUnit.symbol)/min",
            ascentSymbol: classicAscentSymbol,
            ascentValueColor: classicAscentColor(normal: .white),
            ascentArrowColor: classicAscentColor(normal: DatumWatchPalette.unit),
            ndlText: classicNdlText,
            ndlColor: v5ReferenceNdlColor,
            ndlWarningSymbol: v5NdlWarningSymbol,
            ndlBlinking: ndlBlinking && !decoReadingsInvalid,
            ndlA11yValue: classicNdlA11yValue,
            pageIndex: bottomPageIndex,
            pageCount: activePageCount,
            cards: displayConfig.bottomCardFields.prefix(3).map { datumClassicCell($0) },
            gasCode: v5GasLabelText,
            oxygenPercent: tankConfig.oxygenPercent,
            tankStartBar: Int(tankConfig.startBar.rounded()),
            compassManager: compassManager,
            fallbackHeading: heading,
            batteryPercent: batteryPercent,
            batteryIconName: batteryIconName,
            // 20 % 이상은 흰색(값은 상태가 아니다), 그 아래는 호출부의 상태색(DiveMainView.batteryColor: 10–20 % 주의 · < 10 % 위험).
            batteryValueColor: batteryLevel >= 0.20 ? .white : batteryColor,
            gfText: "\(Int(gfLow * 100))/\(Int(gfHigh * 100))",
            bottomOverride: bottomOverride
        )
    }

    /// 사용자 칸 하나 — 라벨 코드·값·단위는 종전 클래식 표(labelFor/valueFor/unitFor) 그대로, 값은 흰색(P03).
    ///   심박 라벨만 심박 잉크(정체성 — 라벨·글리프에만 칠한다).
    private func datumClassicCell(_ field: DiveDataField) -> DatumClassicCell {
        DatumClassicCell(label: labelFor(field),
                         value: valueFor(field),
                         unit: unitFor(field),
                         labelColor: field == .heartRate ? DatumWatchPalette.heart : DatumWatchPalette.label,
                         valueColor: .white,
                         a11yLabel: a11yLabelFor(field),
                         a11yValue: a11yValueFor(field))
    }

    // MARK: - Legacy V4 Body (v5 n 2026-05-28: 사용자 선택형 — 기존 디자인 복원)
    private var legacyBody: some View {
        // v2.1 (2026-09-22, 워치 디자인 점검): 세로 예산. 종전 합계는 18+16+90+4+38+8+77 = 251pt로 캔버스(251pt)를
        //   이미 다 썼고, 그 아래의 페이지 점(간격 4 + 높이 5)은 **화면 밖 y 255~260**에 그려졌다 — 실제 다이브 캡처에서
        //   윗부분 3px만 보였고, 모서리가 둥근 실기기에서는 사실상 안 보인다(4페이지 중 어디인지 알 수 없다).
        //   86pt 수심 숫자가 들어 있는 depthSection(90)은 건드리지 않는다 — 그 프레임이 줄면 minimumScaleFactor가
        //   핵심 숫자를 더 줄인다. 여유가 있는 곳에서만 14pt를 회수한다: 상단 여백 18→16, 상승 속도 카드 38→36,
        //   간격 4→3 · 8→6, 하단 카드 77→70. 합계 237 + 점 9 = 246pt(하단 여백 5pt).
        //   bottomOverride(안전정지·감압 카드)는 점이 없는 분기라 77을 유지한다(16+16+90+3+36+6+77 = 244).
        // v2.1 (2026-09-22, 전체 점검): 상승 속도·NDL 카드 36 → 39. 36pt 프레임에 콘텐츠(9pt 라벨 줄 10.7 + 20pt
        //   값 줄 23.9 + 여백 10 ≈ 45pt)가 들어가지 못해 minimumScaleFactor(0.6)가 NDL을 ~12pt로 눌렀다 — 화면에서
        //   가장 작은 숫자가 NDL이었다(CLAUDE.md '프레임이 콘텐츠보다 짧으면 위계가 조용히 뭉개진다'). NDL ≤ 5분·감압
        //   중에는 8pt 경고 줄이 세 번째 행으로 붙어 카드 테두리 밖으로 넘쳤다. 이제 경고 단어는 값 줄 안(단위 자리)에
        //   들어가고, 카드 안쪽 세로 여백 5 → 1.5, 행 간격 2 → 0으로 콘텐츠 34.6pt가 배율 1로 들어간다.
        //   늘린 3pt는 간격에서만 회수한다: 3 → 2, 6 → 4. 수심 섹션(90)과 하단 카드(70 — 가스 카드가 이미 꽉 찬다)는
        //   그대로다. 합계 16+16+90+2+39+4+70 = 237 + 점 9 = 246pt(하단 여백 5pt), 오버라이드 분기 244pt.
        VStack(spacing: 0) {
            Color.clear.frame(height: 16)
            headerSection.frame(height: 16)
            depthSection.frame(height: 90)
            Spacer().frame(height: 2)
            ascentRateCard
                .padding(.horizontal, hPad)
                .frame(height: 39)
            Spacer().frame(height: 4)
            if let bottomOverride {
                bottomOverride
                    .padding(.horizontal, hPad)
                    .frame(height: 77)
            } else {
                bottomCardContent
                    .padding(.horizontal, hPad)
                    .frame(height: 70)
                // 페이지 인디케이터 (4개 점)
                HStack(spacing: 5) {
                    // v2.0 (감사): 점 개수를 활성 레이아웃과 맞춘다(레거시 4 / V5 5).
                    ForEach(0..<activePageCount, id: \.self) { i in
                        Capsule()
                            .fill(i == bottomPageIndex ? brandCyan : Color(white: 0.35))
                            .frame(width: i == bottomPageIndex ? 10 : 5, height: 5)
                            .animation(reduceMotion ? .none : .easeInOut(duration: 0.2), value: bottomPageIndex)
                    }
                }
                .padding(.top, 4)
                .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - v5 Main Hero (Phase 8d, 2026-05-28: 시안 정합)
    // 시안 좌측 큰 워치 그대로: DEPTH 큰 폰트 + NDL/TTS + STOP/ASC + TEMP/AIR 하단 바
    // 카드 영역/페이지 도트 없음 — Crown 회전으로 풀스크린 swipe card 전환

    // Apple Watch Ultra 49mm reference board recreation.
    // Base canvas: 205 x 251 pt (410 x 502 px @2x).
    private var v5MainHeroNew: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / 205, geo.size.height / 251)
            let fittedWidth = 205 * scale
            let fittedHeight = 251 * scale

            ZStack(alignment: .topLeading) {
                Color.black
                v5ReferenceMainContent
                    .frame(width: 205, height: 251)
                    .scaleEffect(scale, anchor: .topLeading)
                    .offset(
                        x: (geo.size.width - fittedWidth) / 2,
                        y: (geo.size.height - fittedHeight) / 2
                    )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - v5 Info Screen (시안 4 정보화면)
    // DEPTH/NDL/TTS/ASC RATE/TEMP/GAS 각 행 — 좌측 라벨 + 우측 큰 값
    var v5InfoScreenReference: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / 205, geo.size.height / 251)
            let fittedW = 205 * scale
            let fittedH = 251 * scale

            ZStack(alignment: .topLeading) {
                Color.black
                ZStack(alignment: .topLeading) {
                    Color.black
                    // v5 f: 테두리 제거 — 풀스크린 채우기

                    // v2.0.1 (감사 3라운드 · 오너 결정 #1): 알람 원인 칩 — 첫 행 위 상단 여백(y < 30), 시계 왼쪽.
                    if let code = alarmCauseCode {
                        v5AlarmCauseChip(code)
                            .frame(width: 136, alignment: .leading)
                            .position(x: 80, y: 16)   // x 12~148 · y ≈ 9~23
                    }

                    // v1.1.7 (2026-09, 레퍼런스 정합): 행 사이 헤어라인 구분선, 값은 흰색(시안), NDL/상승속도는
                    //   상태 색만 유지(경고/위험일 때만 색 — 정상은 흰색), ASC RATE는 분당 정수(히어로와 동일).
                    VStack(spacing: 0) {
                        Color.clear.frame(height: 30)  // v5 g: status bar 22 → 30. 첫 행의 우측 값이 시스템 시계(y≤28) 아래에서 시작해야 한다.
                        // v1.1.7 (2026-09, 감사): 수심도 알람 색을 따른다. 이 페이지는 NDL·상승속도에
                        //   이미 상태색을 쓰는데 수심만 흰색으로 고정돼, ppO₂·천장 위반·수심 한계처럼
                        //   수심에 걸리는 알람이 화면에 전혀 나타나지 않았다.
                        v5InfoRow(label: "label.depth".localized,     unit: unitSettings.depthUnit.symbol,        value: depthFormatted,                              valueColor: v5DepthAlarmColor)
                        v5InfoDivider
                        // v1.1.7 (2026-09, 오너 요청): 최대 수심 복귀. 시안 리스트는 6행이지만 MAX는 대부분의
                        //   다이브 컴퓨터가 보여 주는 값이고, 히어로에서 MAX 행을 없앨 때 화면 어디에도 남지
                        //   않았다. 수심 바로 아래에 두어 현재/최대가 나란히 읽힌다.
                        v5InfoRow(label: "label.max".localized,       unit: unitSettings.depthUnit.symbol,        value: v5DepthStr(maxDepth),                        valueColor: .white,
                                  a11yValue: Text("\(v5DepthStr(maxDepth)) \(unitSettings.depthUnit.symbol)"))
                        v5InfoDivider
                        v5InfoRow(label: "label.ndl".localized,       unit: "min",                                value: v5NdlText,                                   valueColor: v5ReferenceNdlListColor, a11yValue: v5NdlA11yValue)
                        v5InfoDivider
                        // v2.1 (2026-09-22, 전체 점검): VoiceOver는 화면과 같은 값을 읽는다 — 무효면 '--'(종전 합성값 '-- min').
                        v5InfoRow(label: "label.tts".localized,       unit: "min",                                value: v5TTSText,                          valueColor: v5TTSListColor, a11yValue: v5TTSA11yValue)
                        v5InfoDivider
                        // v1.1.7: VoiceOver 값에 방향(상승/하강)을 포함 — 화살표는 이미지라 낭독되지 않는다.
                        v5InfoRow(label: "label.ascent_rate".localized, unit: v5AscentReferenceUnit,              value: v5AscentReferenceValueText,                  valueColor: v5AscentReadoutColor(),  trailingSymbol: v5AscentSymbol, a11yValue: v5AscentA11yValue, fit: V5AscentReadout.listFit(valueText: v5AscentReferenceValueText))   // v1.1.5: 주의/위험 색 신호(정상대 흰색 유지)
                        v5InfoDivider
                        v5InfoRow(label: "label.temp".localized,      unit: unitSettings.temperatureUnit.symbol,  value: v5TempText,                            valueColor: .white)
                        v5InfoDivider
                        v5InfoRow(label: "label.gas".localized,       unit: nil,                                  value: v5GasLabelText,                              valueColor: .white)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .frame(width: 197, height: 244)
                    .position(x: 102.5, y: 125.5)

                    // v1.1.7 (2026-09, 시안 대조): 열 경계 세로 헤어라인 — 시안 변형4는 라벨/값이
                    //   두 열로 갈린 표다. 히어로의 세로선과 같은 토큰·굵기.
                    Rectangle()
                        .fill(DiveColors.v5ReferenceRule)
                        .frame(width: 0.7, height: 193)
                        .position(x: 102, y: 130)   // 라벨 열 86pt 끝 = 콘텐츠 x16 + 86
                }
                .frame(width: 205, height: 251)
                .scaleEffect(scale, anchor: .topLeading)
                .offset(
                    x: (geo.size.width - fittedW) / 2,
                    y: (geo.size.height - fittedH) / 2
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// 정보 리스트 한 행. `a11yValue`는 VoiceOver가 읽을 값(단위·∞·방향 포함) — 없으면 값+단위로 합성한다.
    /// 정보 리스트 한 행 — 시안 변형4처럼 **2열 표**다.
    ///
    /// v1.1.7 (2026-09, 시안 대조): 종전에는 값을 오른쪽 끝에 붙여(Spacer) 라벨↔값 간격이 110~140pt로
    ///   행마다 달랐다. 시안은 라벨이 x≈21pt, 값이 x≈100pt에서 **왼쪽 정렬**로 시작하는 고정 2열이라
    ///   값의 첫 자리가 세로로 정렬되어 표로 읽힌다. 열 경계에는 히어로와 같은 세로 헤어라인을 둔다.
    ///
    /// 시안과의 한 가지 편차: **단위를 값 쪽에 둔다**(시안은 라벨 옆). 라벨 열에 라벨+단위를 함께
    ///   넣으면 가장 긴 로케일(pl "PRĘDK. WYNURZ." + m/min ≈ 123pt)이 어떤 열 폭에서도 8pt 위로는
    ///   들어가지 않아 잘렸다. 번역을 픽셀에 맞춰 계속 깎는 대신 구조를 바꿨다 — "27.6 m"은 값과 단위가
    ///   붙어 읽히므로 계기로서도 자연스럽다.
    ///
    /// `a11yValue`는 VoiceOver가 읽을 값(단위·∞·방향 포함) — 없으면 값+단위로 합성한다.
    private func v5InfoRow(label: String, unit: String?, value: String, valueColor: Color,
                           trailingSymbol: String? = nil, a11yValue: Text? = nil,
                           fit: V5AscentReadout.Fit? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            // ── 라벨 열 ──
            Text(label)
                .font(.system(size: 11, weight: .heavy))
                .foregroundColor(DiveColors.v5ReferenceBlue)
                .kerning(0.3)
                .lineLimit(1)
                .minimumScaleFactor(0.8)   // 바닥 8.8pt — 마스크 너머 가독 하한 위
                .frame(width: 86, alignment: .leading)

            // ── 값 열 (왼쪽 정렬) — 열 구분선(x 102)에서 6pt 띄운다 ──
            //   폭 예산 87pt: 값 28 + 단위 24 + 화살표 14 + 간격 3×4 + 여백 6 = 84.
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Color.clear.frame(width: 6, height: 1)
                // v1.1.7 (2026-09, 시안 대조): 시안 리스트 값은 SF Pro **regular**(획/높이 0.072 em)다.
                // v2.1 (2026-09-22): `fit`이 있으면(상승 속도 행) 글자 크기를 자릿수 단계로 정하고 값은 fixedSize다.
                //   종전에는 3자리 값에서 SwiftUI가 **값을 버리고 단위를 남겨** `1… ft/min ↑`이 됐다(피트 118 ft/min 재현).
                Text(value)
                    .font(.system(size: fit?.value ?? 22, weight: .regular))
                    .foregroundColor(valueColor)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(fit == nil ? 0.7 : 1.0)
                    .fixedSize(horizontal: fit != nil, vertical: false)
                    .layoutPriority(fit == nil ? 0 : 2)
                if let unit {
                    Text(unit)
                        .font(.system(size: fit?.unit ?? 9, weight: .medium))
                        .foregroundColor(DiveColors.v5LabelGray)
                        .lineLimit(1)
                        .minimumScaleFactor(fit == nil ? 0.85 : 1.0)
                        .fixedSize(horizontal: fit != nil, vertical: false)
                }
                if let sym = trailingSymbol {
                    Image(systemName: sym)
                        .font(.system(size: fit?.arrow ?? 14, weight: .semibold))   // v1.1.7: 값 높이에 맞춤(시안)
                        .foregroundColor(valueColor)
                }
                Spacer(minLength: 0)
            }
        }
        // v1.1.7: 30→27. 7행(MAX 추가)이 하단 페이지 점을 침범하지 않는 높이이고,
        //   시안 실측 행 높이(195px/6 ≈ 27.3pt)와도 일치한다.
        .frame(height: 27)
        // v1.1.7 (2026-09, 감사): 한 행 = 한 요소. 종전에는 라벨·단위·값·화살표가 별개 요소로 쪼개져
        //   VoiceOver가 "TTS" "min" "4"를 따로 읽었고, 화살표는 이름 없는 이미지로 남았다.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityValue(a11yValue ?? Text(unit.map { "\(value) \($0)" } ?? value))
    }

    // MARK: - v1.1.7 레퍼런스 정합 헬퍼

    /// 상승/하강 속도 VoiceOver 값 — 숫자·단위에 방향을 붙인다(화살표 아이콘은 낭독되지 않는다).
    private var v5AscentA11yValue: Text {
        let magnitude = "\(v5AscentReferenceValueText) \(v5AscentReferenceUnit)"
        guard let sym = v5AscentSymbol else { return Text(magnitude) }
        let dir = (sym == "arrow.up") ? "a11y.ascending".localized : "a11y.descending".localized
        return Text("\(magnitude), \(dir)")
    }

    /// NDL VoiceOver 값 — ∞는 "무제한", 그 외 "%d 분".
    /// v2.1 (2026-09-22, 전체 점검): 수심 파생값이 무효면(센서 상실 hold를 접었을 때·수중 재부팅 복구 대기) 화면과 같은
    ///   '--'를 읽는다. 종전에는 화면이 '--'인데 V5의 페이지 1·2·3이 '무제한' 또는 멈춘 분 수를 읽었다 — 클래식
    ///   경로(classicNdlA11yValue)만 이 분기를 갖고 있었다. 판정은 순수 함수 ndlA11yString 하나다.
    private var v5NdlA11yValue: Text {
        Text(Self.ndlA11yString(shownMinutes: shownNdl, unavailable: ndlTtsTextUnavailable))
    }

    /// TTS VoiceOver 값 — 화면의 v5TTSText와 같은 판정(무효면 '--', 그 외 "%d 분").
    /// v2.1 (2026-09-22, 전체 점검): 페이지 2는 v5ComputedTTS를 직접 읽어, 수심이 0으로 강제된 hold·복구 대기에서
    ///   화면은 '--'인데 음성은 '0분'이었다.
    var v5TTSA11yValue: Text {
        Text(Self.ttsA11yString(minutes: v5ComputedTTS, unavailable: ndlTtsTextUnavailable))
    }

    /// NDL VoiceOver 문자열(순수) — 무효 '--' / 99 이상 '무제한' / 그 외 분.
    static func ndlA11yString(shownMinutes: Int, unavailable: Bool) -> String {
        if unavailable { return "--" }
        return shownMinutes >= 99 ? "a11y.unlimited".localized
                                  : String(format: "a11y.minutes_value".localized, shownMinutes)
    }

    /// TTS VoiceOver 문자열(순수) — 무효 '--' / 그 외 분.
    static func ttsA11yString(minutes: Int, unavailable: Bool) -> String {
        unavailable ? "--" : String(format: "a11y.minutes_value".localized, minutes)
    }

    /// 리스트 행 구분선
    private var v5InfoDivider: some View {
        // v1.1.7 (2026-09, 감사): 0.12 리터럴 → 공용 토큰. 리스트만 다른 굵기를 쓰고 있었다.
        Rectangle().fill(DiveColors.v5ReferenceRule).frame(height: 0.7)
    }

    /// 히어로 격자 — 시안에는 **채워진 타일이 없다**. 검정 배경 위 헤어라인만으로 칸을 나눈다.
    ///
    /// v1.1.7 (2026-09, 오너 지적 "레퍼런스 이미지에는 타일이 없는데 왜 타일이 적용이 되어있어?"):
    ///   둥근 사각형 카드(v5Card #1C1C1E)를 넣었던 것을 되돌린다. 시안 4개 패널(히어로·변형 1·3·4) 모두
    ///   같은 규칙이다 — 밴드 사이 수평 헤어라인, 밴드를 둘로 가르는 수직 헤어라인 하나, 배경은 순수 검정.
    ///
    /// 좌표는 시안 히어로 실측(원본 화면 사각형 x 95..339 / y 91..390 = 244×299px, 종횡비 0.816 = 205/251)을
    /// 205×251 캔버스로 환산한 값이다:
    ///   수평선  y = 200.5·281.5·343.5px → 91.9·159.9·212.0pt  → 레일·판독부 높이에 맞춰 101 / 165 / 215
    ///   수직선  x = 211.5px → 97.9pt 실측. 코드는 콘텐츠 열(40~200)의 중앙 120pt에 그린다 —
    ///           시안 히어로는 사진이라 오른쪽이 원근으로 눌려 실측 x가 왼쪽으로 치우친다(평면 렌더인
    ///           변형 패널에서는 중앙). 밴드 2·3만 관통하고 밴드 4(온도/가스 행)에는 없다.
    ///   좌측 시작 x = 112px(레일 바로 오른쪽) → 40pt, 우측 = 화면 오른쪽 끝 → 200pt
    /// v2.0 (감사): 밴드 **경계**선 — 안전정지/감압 카드가 떠 있어도 항상 그린다.
    ///   y 101은 판독부와 카드 영역을, y 215는 카드 영역과 하단 바를 가르는 선이고
    ///   카드(y 103~215)를 관통하지 않는다. 종전에는 격자 전체가 else 분기에 있어
    ///   isSafetyStopActive(= showSafetyStopOverlay || decoStopActive)인 동안 —
    ///   즉 거의 모든 다이빙의 마지막 3분과 모든 감압 정지에서 — 히어로의 헤어라인이
    ///   통째로 사라져 '검정 + 헤어라인'이라는 시안 언어가 가장 중요한 상태에서만 무너졌다.
    private var v5ReferenceBandEdges: some View {
        ZStack(alignment: .topLeading) {
            v5GridHLine(y: 101)
            v5GridHLine(y: 215)
        }
    }

    /// 카드를 관통하는 내부 격자 — 카드가 없을 때만 그린다.
    private var v5ReferenceGridLines: some View {
        ZStack(alignment: .topLeading) {
            v5GridHLine(y: 165)
            // 세로선: 첫 수평선에서 마지막 수평선까지(온도/가스 행은 가르지 않는다 — 시안 실측 y 209..343px)
            Rectangle()
                .fill(DiveColors.v5ReferenceRule)
                .frame(width: 0.7, height: 114)
                .position(x: 120, y: 158)
        }
    }
    /// 수평 헤어라인 — 레일(x 2..38) 오른쪽부터 화면 오른쪽 끝까지(x 40..200).
    private func v5GridHLine(y: CGFloat) -> some View {
        Rectangle()
            .fill(DiveColors.v5ReferenceRule)
            .frame(width: 160, height: 0.7)
            .position(x: 120, y: y)
    }

    /// NDL 색 — 시안 라임 그린(안전) + 기존 상태 임계(경고/위험) 그대로.
    /// v1.1.7 (2026-09, 감사): 위험 임계를 **범위 초과보다 먼저** 본다. 종전에는 센서 범위를 넘으면
    ///   NDL이 몇 분이든 주황이라, 45 m에서 NDL 4분이 주황(주의)으로 보였다 — 같은 NDL이 39 m에서는
    ///   빨강(위험)이다. 더 위험한 상태가 덜 위험해 보이는 방향의 색 강등이라 순서를 바로잡았다.
    var v5ReferenceNdlColor: Color {
        if decoReadingsInvalid { return Self.invalidDecoValueColor }
        guard shownNdl < 99 else { return v5DepthOutOfRange ? DiveColors.v5AccentOrange : DiveColors.v5ReferenceGreen }
        if shownNdl < DiveThresholds.ndlColorDangerMinutes { return DiveColors.v5AccentRed }
        if v5DepthOutOfRange { return DiveColors.v5AccentOrange }
        if shownNdl < DiveThresholds.ndlColorWarnMinutes  { return DiveColors.v5AccentOrange }
        return DiveColors.v5ReferenceGreen
    }
    /// 리스트 페이지용 — 시안은 정상 시 흰색. 상태 색은 경고/위험일 때만.
    var v5ReferenceNdlListColor: Color {
        if decoReadingsInvalid { return Self.invalidDecoValueColor }
        guard shownNdl < 99 else { return v5DepthOutOfRange ? DiveColors.v5AccentOrange : .white }
        if shownNdl < DiveThresholds.ndlColorDangerMinutes { return DiveColors.v5AccentRed }   // 위험 우선
        if v5DepthOutOfRange { return DiveColors.v5AccentOrange }
        if shownNdl < DiveThresholds.ndlColorWarnMinutes  { return DiveColors.v5AccentOrange }
        return .white
    }

    /// 상승속도 표시값 — 사용자 단위 분당 정수(m/min 또는 ft/min).
    /// v1.1.7 (2026-09 리뷰 정정): 시안의 "m/s 소수 1자리"를 그대로 옮기면 알람 밴드 9/12/15 m/min이
    ///   0.15/0.20/0.25 → 화면에는 "0.2/0.2/0.3"으로 뭉개져 주의와 위험을 숫자로 구분할 수 없다.
    ///   다이버 교육 단위(m/min)와 이 앱의 임계 단위가 같으므로 분당 정수를 유지한다 — 시안과의 유일한 의도적 편차.
    var v5AscentReferenceValueText: String {
        ascentReadoutUnavailable ? "--" : "\(V5AscentReadout.displayInt(v5AscentDisplayValue))"
    }
    var v5AscentReferenceUnit: String {
        unitSettings.depthUnit.symbol + "/min"
    }

    /// 셰브런 기둥 칸 수 — 시안처럼 화면 높이를 채우는 10칸.
    var v5AscentChevronTotal: Int { 10 }
    /// 켜지는 칸 수 — 2 m/min당 1칸, 최대 10(=20 m/min). 정지(<0.3 m/min)면 0.
    /// 알람 밴드와의 대응: 주의 9 m/min ≈ 5칸, 위험 12 ≈ 6칸, 심각 15 ≈ 8칸.
    var v5AscentChevronCount: Int {
        // v2.0.2 (2026-09): 수심 파생값이 무효면 0칸. 페이지2에 앉은 다이버는 'ASC --' 옆에서 멈춘
        //   5~8칸 기둥을 실측 상승속도로 읽는다 — hold 계약('수심 파생값 전부 --')의 같은 항목이다.
        if ascentReadoutUnavailable { return 0 }
        let r = abs(v5EffectiveAscentRateMpm)
        if r < 0.3 { return 0 }
        return min(v5AscentChevronTotal, Int(ceil(r / 2.0)))
    }
    /// 셰브런 색 — 정상 파랑, 주의(>9) 주황, 위험(>12) 빨강. DiveThresholds 단일 소스.
    /// 경고색은 **상승 중에만** — AlarmEngine의 상승속도 알람은 상승에만 발화하므로 하강 스택을
    /// 빨갛게 칠하면 존재하지 않는 경보를 시사한다(리뷰 지적).
    var v5AscentChevronColor: Color {
        guard v5EffectiveAscentRateMps < -0.005 else { return DiveColors.v5ReferenceBlue }
        let r = abs(v5EffectiveAscentRateMpm)
        if r > DiveThresholds.ascentColorCriticalMpm { return DiveColors.v5AccentRed }
        if r > DiveThresholds.ascentColorWarnMpm { return DiveColors.v5AccentOrange }
        return DiveColors.v5ReferenceBlue
    }

    /// 알람 깜빡임 래퍼 — 판독부와 동일 규칙(알람일 때만 TimelineView, 평상시 정적).
    @ViewBuilder
    /// v2.0 (감사): private → internal — 위 v5AlarmCauseChip과 같은 이유(페이지 4 extension).
    func v5Flashing<Content: View>(_ content: Content) -> some View {
        if alarmFlashing {
            TimelineView(.animation(minimumInterval: 1.0 / 12.0)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                // 판독부와 동일 진폭 — 저점에서도 대형 텍스트 최소 대비(3:1) 위.
                let phase = 0.86 + sin(t * 2 * .pi * 1.6) * 0.14
                content.opacity(phase)
            }
        } else {
            content
        }
    }

    // MARK: - 페이지 1: 원형 수심 다이얼 (시안 두 번째 변형)



    // MARK: - 페이지 2: STOP AT + 상승 셰브런 (시안 세 번째 변형)

    var v5StopChevronPage: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / 205, geo.size.height / 251)
            let fittedW = 205 * scale
            let fittedH = 251 * scale

            ZStack(alignment: .topLeading) {
                Color.black
                ZStack(alignment: .topLeading) {
                    Color.black

                    // 상단 DEPTH 판독부(레일 없음 → 좌측 여백만)
                    VStack(alignment: .leading, spacing: -5) {
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            // v2.0.1 (감사 3라운드 · 오너 결정 #1): 알람 원인 칩 — 히어로와 같은 규칙. 워터락 중 크라운은
                            //   페이지를 넘기지 않으므로, 상승하며 이 페이지를 보던 다이버도 여기서 원인을 받아야 한다.
                            if let code = alarmCauseCode {
                                v5AlarmCauseChip(code)
                            } else {
                                Text("DEPTH")
                                    .font(.system(size: 11.5, weight: .heavy))
                                    .foregroundColor(DiveColors.v5ReferenceBlue)
                                Text(unitSettings.depthUnit.symbol)
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(DiveColors.v5LabelGray)   // v1.1.7: 단위 회색 통일
                                if decoRequired && isDiving {
                                    Text("DECO")
                                        .font(.system(size: 9, weight: .heavy))
                                        .foregroundColor(.white).kerning(0.5)
                                        .padding(.horizontal, 5).padding(.vertical, 1.5)
                                        .background(DiveColors.v5AccentRed).clipShape(Capsule())
                                }
                            }
                        }
                        .frame(width: 136, alignment: .leading)   // v2.0.1: x 12~148 — 칩이 시스템 시계(x ≥ 150)에 닿지 않게
                        v5Flashing(
                            Text(depthFormatted)
                                .font(.system(size: 62, weight: .semibold))   // v1.1.7: 히어로와 동일
                                .foregroundColor(v5DepthAlarmColor)
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                        )
                    }
                    // v2.0 (감사): 78 → 83. 히어로 판독부(L744)와 같은 62pt 숫자·같은 VStack인데 프레임만
                    //   5pt 짧아, minimumScaleFactor(0.6)가 이 페이지에서만 숫자를 눌렀다 — CLAUDE.md가
                    //   경고한 '프레임이 콘텐츠보다 짧으면 SwiftUI가 조용히 위계를 뭉갠다'와 같은 형태다.
                    //   하필 페이지 2는 다이버가 **상승하면서** 보는 화면이다. 바닥(y101, 첫 헤어라인)을
                    //   유지하려고 중심을 62 → 59.5로 올린다. 라벨 줄 잉크는 x 102에서 끝나 시계존과 무관.
                    .frame(width: 140, height: 83, alignment: .topLeading)
                    .position(x: 82, y: 59.5)   // x 12~152, y 18~101
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text("a11y.current_depth".localized))
                    .accessibilityValue(Text("\(depthFormatted) \(unitSettings.depthUnit.symbol)"))

                    // v1.1.7 (2026-09, 시안 변형3 정합): 히어로와 같은 헤어라인 격자 — 밴드 사이 수평선,
                    //   NDL/TTS를 가르는 수직선. 선은 셰브런 기둥(x 158~) 앞에서 끝난다.
                    v5StopPageHLine(y: 101)
                    v5StopPageHLine(y: 160)

                    // STOP AT
                    VStack(alignment: .leading, spacing: 4) {
                        // 시안 실측: STOP AT 라벨만 흰색(히어로와 동일 규칙)
                        // v2.0.1: 감압 정지 중에는 히어로와 같은 술어로 빨강 — 두 페이지가 같은 말을 한다.
                        Text("STOP AT")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundColor(v5DecoPriority ? DiveColors.v5AccentRed : .white)
                            .kerning(0.3)
                        Text(v5ReferenceStopText)
                            .font(.system(size: 22, weight: .regular))
                            // v2.0 (감사 회귀 수정): 히어로(L1091)와 같은 술어를 쓴다.
                            //   종전 `== "--"`는 STOP AT이 '예정된 안전정지'를 표시하게 된 뒤로 낡았다 —
                            //   예정(5m/3:00)과 실제 진행 중인 정지가 둘 다 흰색이라 구분되지 않았다.
                            // v2.1 (2026-09-22, 전체 점검): 색 판정을 v5ReferenceStopValueColor 하나로 — 멈춘 안전정지(주황)가 추가됐다.
                            .foregroundColor(v5ReferenceStopValueColor)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        // v1.1.7 (2026-09): 히어로가 감압 중에도 격자를 유지하게 되면서, 다단계 스케줄의
                        //   '이 정지 다음에도 더 있다'는 사실은 이 페이지가 맡는다. 히어로의 STOP AT은
                        //   다음 정지 하나만 말하므로, 총 개수를 모르면 상승 계획을 세울 수 없다.
                        // v2.1 (2026-09-22, 전체 점검): 문구의 숫자는 같은 페이지 TTS 칸과 **같은 값**이다(v5DecoTotalLineText).
                        if let totalLine = v5DecoTotalLineText {
                            Text(totalLine)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(DiveColors.v5LabelGray)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                    }
                    .frame(width: 140, height: 51, alignment: .leading)
                    .position(x: 82, y: 130)   // 밴드 101~160
                    .accessibilityElement(children: .combine)

                    // 우측 상승 셰브런 기둥 — 시안처럼 화면 높이를 거의 다 쓰는 10칸 스택.
                    //   켜진 칸이 상승속도(2 m/min당 1칸), 나머지는 어둡게. 켜짐/꺼짐 경계에 흰 ◀ 마커.
                    V5AscentChevrons(
                        litCount: v5AscentChevronCount,
                        total: v5AscentChevronTotal,
                        color: v5AscentChevronColor,
                        pointsUp: !(v5EffectiveAscentRateMps > 0.005),
                        glyphSize: 17,
                        showsMarker: true
                    )
                    .frame(width: 34, height: 188)
                    .position(x: 178, y: 138)   // x 161~195, y 44~232 — 위는 시스템 시계(≤29) 아래에서 시작
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("a11y.ascent_rate".localized))
                    .accessibilityValue(Text("\(v5AscentReferenceValueText) \(v5AscentReferenceUnit)"))

                    // 하단 NDL | TTS
                    HStack(spacing: 0) {
                        v5StopPageStat(label: "NDL", unit: "min", value: v5NdlText,
                                       labelColor: DiveColors.v5ReferenceGreen, valueColor: v5ReferenceNdlColor)
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel(Text("a11y.ndl".localized))
                            .accessibilityValue(v5NdlA11yValue)
                        Rectangle().fill(DiveColors.v5ReferenceRule).frame(width: 0.7, height: 46)
                        v5StopPageStat(label: "TTS", unit: "min", value: v5TTSText,
                                       labelColor: DiveColors.v5ReferenceBlue, valueColor: v5TTSValueColor)
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel(Text("TTS"))
                            .accessibilityValue(v5TTSA11yValue)   // v2.1: 무효면 화면과 같은 '--'
                    }
                    .frame(width: 146, height: 60)
                    .position(x: 85, y: 195)   // 밴드 160~230, 셰브런 기둥 왼쪽
                }
                .frame(width: 205, height: 251)
                .scaleEffect(scale, anchor: .topLeading)
                .offset(x: (geo.size.width - fittedW) / 2, y: (geo.size.height - fittedH) / 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// 페이지2 수평 헤어라인 — 왼쪽 여백(12)에서 셰브런 기둥 앞(158)까지.
    private func v5StopPageHLine(y: CGFloat) -> some View {
        Rectangle()
            .fill(DiveColors.v5ReferenceRule)
            .frame(width: 146, height: 0.7)
            .position(x: 85, y: y)
    }

    private func v5StopPageStat(label: String, unit: String, value: String,
                                labelColor: Color, valueColor: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(label).font(.system(size: 9, weight: .heavy)).foregroundColor(labelColor)
                Text(unit).font(.system(size: 9, weight: .medium)).foregroundColor(DiveColors.v5LabelGray)   // 8pt 금지
            }
            Text(value)
                .font(.system(size: 32, weight: .semibold))   // v1.1.7: heavy rounded → semibold 기본 SF
                .foregroundColor(valueColor)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .padding(.leading, 12)
        .accessibilityElement(children: .ignore)   // 호출부가 단위·∞ 처리된 라벨/값을 지정
    }

    private var v5ReferenceMainContent: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / 205, geo.size.height / 251)
            let fittedW = 205 * scale
            let fittedH = 251 * scale

            ZStack(alignment: .topLeading) {
                Color.black
                ZStack(alignment: .topLeading) {
            Color.black

            // v1.1.7 (2026-09, 감사): 눈금 상한을 고정 40에서 확장형으로. 40 m를 넘으면 채움이 포화해
            //   40.0 m와 45.0 m가 픽셀 단위로 같은 그림이었다 — 센서 한계를 넘어선 순간이 게이지에
            //   전혀 나타나지 않는다. 10 m 단위로 올려 라벨(0/10/…)도 함께 따라간다.
            // v2.1 (2026-09-22, 전체 점검): 수심 파생값이 무효면 레일도 '판독 없음'을 그린다(isValid).
            //   호출부는 이 상태에서 depthMeters를 0으로 넘기므로 채움이 사라져 **수면(0 m)과 픽셀 단위로 같은 그림**이었다 —
            //   판독부는 빨간 '--'인데 유일한 그래픽 수심계는 '수면'이라고 말했다(25 m에 있을 수도 있다).
            //   나침반 베젤(V5CompassDepthDial)과 같은 규칙: 판독부만 지우면 계기가 같은 거짓말을 한다.
            V5ReferenceDepthGauge(
                currentDepth: depthMeters,
                maxScale: max(40, (max(depthMeters, maxDepth) / 10.0).rounded(.up) * 10.0),
                accentColor: DiveColors.v5ReferenceBlue,
                isFeet: unitSettings.depthUnit == .feet,
                highlightColor: DiveColors.v5ReferenceBlueBright,   // v1.1.7: 현재 수심 하이라이트(시안)
                isValid: !depthDerivedValuesUnavailable
            )
            // v1.1.7 (2026-09, 감사): 레일은 눈금 0/10/20/30/40을 그린다 — VoiceOver가 이를 값 다섯 개로
            //   읽어 실제 수심 판독부보다 먼저 나온다. 수심은 판독부가 라벨·값으로 말하므로 레일은 장식이다.
            .accessibilityHidden(true)
            // v1.1.7 (2026-09): 게이지가 실제로 그리는 범위는 프레임 안 x 0..33뿐이라(라벨 0..16, 눈금 ~28,
            //   띠 18..33) 42→36으로 줄여도 잘리지 않는다. 남는 6pt는 콘텐츠 열로 간다 — 시안은 레일이
            //   화면 왼쪽에 바짝 붙고 큰 숫자가 그 바로 오른쪽에서 시작한다.
            .frame(width: 36, height: 181)
            .position(x: 20, y: 122)   // x 2~38

            // v1.1.7 (2026-09, 시안 정합): 판독부는 레일 바로 오른쪽(x 40)에서 화면 오른쪽 끝(200)까지.
            //   시안의 큰 수심 숫자도 레일에 붙어 왼쪽 정렬이다(종전 x 57은 17pt 더 안쪽이었다).
            //   v1.1.7 (2026-09, 감사): 높이 78→83. 라벨 13 + 62pt 숫자(행높이 ≈74) − 겹침 5 = 82가
            //   78 프레임에 눌려 숫자가 ~58pt로 렌더됐다. 위로 5pt 늘려도 라벨 줄은 x 148로 이미
            //   시계를 피하므로 충돌하지 않는다.
            //   v1.1.7 (2026-09, 감사): 셀은 .padding(.leading, 6)로 x 46에서 시작하는데 판독부와
            //   하단 바는 x 40이라 히어로에 왼쪽 가장자리가 둘 있었다. 시안은 하나다 — 6pt를 맞춘다.
            v5ReferenceDepthReadout
                .padding(.leading, 6)
                .frame(width: 160, height: 83, alignment: .topLeading)
                .position(x: 120, y: 59.5)  // x 40~200(콘텐츠 46~), y 18~101


            // v2.0 (감사): 밴드 경계선은 분기 밖 — 카드가 떠도 격자 구조가 유지된다.
            v5ReferenceBandEdges

            // v5 k (2026-05-28): 안전정지/DECO 활성 시 4 카드 영역을 대형 안전정지 정보로 교체
            if isSafetyStopActive {
                // v1.1.7 (2026-09, 리뷰 정정): 122→107·y170→168.5 (y 115~222) — 종전 카드 하단(231)이
                //   하단 바(224.5~)를 6.5pt 덮어 온도·가스 글리프 상단을 갈랐다. 이제 바(222.5~) 위에서 끝난다.
                v5SafetyStopInlineCard
                    .frame(width: 160, height: 112)
                    .position(x: 120, y: 159)   // 격자와 동일 풋프린트 x 40~200, y 103~215
            } else {
                // v1.1.7 (2026-09, 시안 대조): **감압 중에도 격자를 유지한다.**
                //   시안의 히어로 패널 자체가 감압 화면이다 — STOP AT "15m / 2:00"과 TTS가 NDL·ASC RATE와
                //   같은 헤어라인 격자 안에 있고 카드는 없다. 종전에는 decoRequired면 bottomOverride
                //   (decoBottomCard)가 격자 전체를 둥근 타일로 덮어, 오너가 거부한 타일이 가장 중요한
                //   순간에 되살아나고 ASC RATE·STOP AT이 화면에서 사라졌다.
                //   격자는 이미 감압을 표현한다: NDL 칸 → 빨간 0(shownNdl), STOP AT 칸 → v5StopAtText "18m / 1:00"
                //   (감압 정지 중 빨간 라벨), TTS 칸 → 수면까지 총 시간, 라벨 줄 → DECO 배지.
                //   다단계 스케줄(+N개)은 페이지2의 STOP AT 밴드가 이어받는다.
                //   (bottomOverride는 레거시 레이아웃 경로에서 계속 쓰인다 — legacyBody 참조.)
                v5ReferenceGridLines   // v1.1.7 (시안 정합): 헤어라인 격자 — 안전정지/감압 카드가 없을 때만
                // v2.0.1 (오너 피드백 2026-09-17): **감압 중에도 이 칸은 NDL이다.** 종전에는 감압 의무가 생기면
                //   이 칸 전체를 "STOP <수심> ↑"로 바꿨는데, 같은 정지 수심·시간이 바로 아래 STOP AT("9m / 1:00")에
                //   있어 중복이었고 NDL은 화면에서 사라졌다. 이제 NDL은 항상 여기 있고, 감압 의무 중에는
                //   shownNdl이 0이라 빨간 0 + 경고 삼각형으로 '무감압 한계 초과'를 말한다. 정지 수심·시간은
                //   STOP AT 하나가 맡고, 감압 정지 중에는 그 라벨을 빨강으로 올린다(v5ReferenceStopAt).
                v5ReferenceMetric(
                    label: "NDL",
                    unit: "min",
                    value: v5NdlText,
                    labelColor: DiveColors.v5ReferenceGreen,
                    valueColor: v5ReferenceNdlColor,
                    valueFontSize: 42,          // v1.1.7: 시안 NDL 캡 30.8pt ≈ 42pt
                    trailingSymbol: v5NdlWarningSymbol,   // v5 r: 색맹 대비 경고 아이콘
                    symbolColor: v5NdlColor
                )
                .frame(width: 80, height: 64)
                .position(x: 80, y: 133)

                v5ReferenceMetric(
                    label: "TTS",
                    unit: "min",
                    value: v5TTSText,
                    labelColor: DiveColors.v5ReferenceBlue,
                    valueColor: v5TTSValueColor,   // v1.1.7: 시안 실측 #AFD6F3 — 라벨보다 밝고 옅다(수심 상실 래치면 중립 회색)
                    valueFontSize: 38,                        // v1.1.7: 시안 TTS 캡 27.8pt ≈ 38pt — NDL(42)보다 한 단 작다
                    leadingSymbol: "arrowtriangle.up.fill",   // v1.1.7: 시안의 ▲ 마커(값 앞)
                    symbolColor: v5TTSValueColor
                )
                .frame(width: 80, height: 64)
                .position(x: 160, y: 133)

                // v1.1.7 (2026-09, 레퍼런스 정합): 하단 좌측 셀은 시안대로 항상 STOP AT.
                //   (종전 v5 f의 심박수는 시안에 없어 내렸고 코드도 제거했다.)
                //   감압 정지의 수심·시간은 STOP AT 값("15m / 2:00") 한 곳에만 있다 — v2.0.1에서 NDL 칸의 중복 표시를
                //   없앴다(위). 안전정지 중에는 이 타일들이 그려지지 않고
                //   v5SafetyStopInlineCard가 카운트다운을 담당한다(카운트다운 텍스트는 페이지2에서도 보인다).
                v5ReferenceStopAt
                    .frame(width: 80, height: 46)
                    .position(x: 80, y: 190)

                v5ReferenceAscRate
                    .frame(width: 80, height: 46)
                    .position(x: 160, y: 190)
            }

            // 2.2 (오너 결정 §4): 왼쪽 여백은 바가 폭 맞춤 단계로 정한다(평상시 6 = 셀과 같은 x 46, 좁힘 단계 0).
            //   프레임 160 = TechnicalBarLayout.frameWidth.
            v5ReferenceBottomBar
                .frame(width: 160, height: 18)
                .position(x: 120, y: 227)  // 격자 마지막 선(215) 아래 밴드, x는 격자와 동일(40~200)

            // v1.1.7 (2026-09, 오너 결정): OC 뱃지·물방울은 그리지 않는다 — 시계는 시스템 상태바가 그리고,
            //   OC 뱃지는 그 시계와 겹쳐 오너가 삭제를 지시했다(v5 d와 동일 결정).

                }
                .frame(width: 205, height: 251)
                .scaleEffect(scale, anchor: .topLeading)
                .offset(
                    x: (geo.size.width - fittedW) / 2,
                    y: (geo.size.height - fittedH) / 2
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// v5 r (2026-05-29): Crown 페이지 인디케이터 — v1.1.7: 하단 중앙 가로 4도트(현재만 파랑)
    /// 크라운 페이지 1 — 시안의 원형 계기(나침반 베젤 링 + 중앙 수심).
    /// 관찰(@ObservedObject)은 V5CompassDepthPage 안에만 있다 — 이 화면은 CompassManager를 관찰하지 않는다.
    private var v5CompassDepthPage: some View {
        V5CompassDepthPage(
            compassManager: compassManager,
            fallbackHeading: heading,
            depthText: depthFormatted,
            depthUnit: unitSettings.depthUnit.symbol,
            ndlText: v5NdlText,
            ndlColor: v5ReferenceNdlColor,
            // v2.1 (2026-09-22, 전체 점검): 종전 `ndlIsUnlimited: shownNdl >= 99`는 무효 상태를 보지 않아, 화면이 '--'인데
            //   '무제한'을 읽었다. VoiceOver 값은 다른 페이지와 같은 접근자에서 온다.
            ndlA11yValue: v5NdlA11yValue,
            ttsText: v5TTSText,
            ttsA11yValue: v5TTSA11yValue,
            gasText: v5GasLabelText,
            alarmLevelRaw: alarmLevelRaw,
            alarmFlashing: alarmFlashing,
            alarmCauseCode: alarmCauseCode,
            alarmCauseIcon: alarmCauseIcon,
            alarmCauseColor: alarmCauseColor,
            ttsColor: v5TTSValueColor
        )
    }

    private var v5PageDots: some View {
        // v1.1.7 (2026-09, 레퍼런스 정합): 우측 세로 → 하단 중앙 가로. 시안 4장 모두 하단 중앙에 점이 있다.
        HStack(spacing: 5) {
            ForEach(0..<pageCount, id: \.self) { i in
                Circle()
                    // v1.1.7 (2026-09, 감사): 활성 점을 흰색으로 — 시안 4개 패널 모두 활성 흰색·비활성 회색.
                    .fill(i == bottomPageIndex ? Color.white : Color.white.opacity(0.25))
                    .frame(width: i == bottomPageIndex ? 5 : 4, height: i == bottomPageIndex ? 5 : 4)
            }
        }
        .padding(.bottom, 3)
        .accessibilityHidden(true)
    }

    /// DEPTH 큰 숫자 (알람 색상 적용) — 깜빡임 여부에 따라 정적/TimelineView로 감싸짐
    private var v5DepthNumberText: some View {
        // v1.1.7 (2026-09, 시안 대조): 56 heavy rounded → 62 semibold(기본 SF).
        //   시안 실측 캡 46.9pt(≈65pt 폰트) 대비 빌드는 38.9pt로 17% 작았고, 획/높이가 16% 대 29%로
        //   두 배 가까이 굵었다. 시안 숫자는 획 끝이 각진 SF Pro semibold다 — rounded heavy는 다른 서체다.
        Text(depthFormatted)
            .font(.system(size: 62, weight: .semibold))
            .foregroundColor(v5DepthAlarmColor)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            // v5 r (2026-05-29): tracking(-2.2) 제거 — 음수 자간이 마지막 글자(특히 단일 "0")의
            //   오른쪽 끝을 잘라냄. monospacedDigit + minimumScaleFactor만으로 "40.0"도 충분히 들어감.
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text("a11y.current_depth".localized))
            .accessibilityValue(Text("\(depthFormatted) \(unitSettings.depthUnit.symbol)"))
            // v5 d: 디버그 모드일 때 DEPTH 숫자 탭 → 디버그 패널 열기
            .contentShape(Rectangle())
            .onTapGesture {
                if isDebugMode { onDebugTap?() }
            }
    }

    /// 알람 원인 칩 — 수심 라벨 줄 전체(x 40~148, 108pt). 시스템 시계 영역을 침범하지 않는 최대 폭이다.
    /// 칩 = 좌우 여백 10 + (아이콘 12 + 간격 3) → 짧은 코드는 텍스트에 83pt, 긴 코드는 아이콘을 빼 98pt.
    /// 9pt heavy 대문자 평균 ≈ 6pt/자이므로 가장 긴 de "40M AUFSTEIGEN↑"(15자 ≈ 90pt)도 98pt 안에 들어간다.
    /// 2.2 통합 w2: 수심 한계 칩은 'SHALLOWER' 계열이 됐다 — 가장 넓은 것은 피트 es·pt-BR "131FT MENOS PROF."(94pt, 바닥 0.9에서
    ///   ≈ 8.8pt로 들어간다), 미터 코드는 모두 축소 없이 들어간다(AscendWordingTests가 UIFont로 잰다).
    /// v2.0 (감사): private → internal. 페이지 4(가스·탱크)는 별도 파일의 extension이라
    ///   Swift의 파일 스코프 private으로는 이 헬퍼를 쓸 수 없었다. 그 페이지에도 알람 원인을
    ///   띄우기 위해 가시성만 연다(모듈 내부).
    func v5AlarmCauseChip(_ code: String) -> some View {
        // v2.0.1: 본체를 V5AlarmCauseChip으로 옮겼다 — 나침반 페이지(별도 구조체)도 같은 칩을 그려야 한다.
        V5AlarmCauseChip(code: code, icon: alarmCauseIcon, color: alarmCauseColor)
    }

    private var v5ReferenceDepthReadout: some View {
        VStack(alignment: .leading, spacing: -5) {
            // 라벨 줄 — 평상시 "DEPTH m"(+감압 배지), 알람 중에는 원인 칩이 줄을 통째로 쓴다.
            //
            // v1.1.7 (2026-09): 이 줄은 **시스템 시계와 같은 높이**다. 시계는 워치OS가 오른쪽 위
            //   (Ultra 49mm 기준 대략 x 150~193, y 8~28)에 그리고 앱은 그 위에 그릴 수 없다 —
            //   오너가 삭제를 지시한 OC 뱃지가 정확히 그 자리에서 시계와 겹쳤다. 그래서 이 줄의
            //   내용은 x 148을 넘지 않는다(칩 최대 102pt = x 46~148 — 판독부의 leading 6 포함).
            //   칩이 있으면 "DEPTH"와 단위를 둘 다 접는다: de "40M AUFSTEIGEN↑"(15자 ≈ 90pt — 2.2 통합 w2부터 "40M FLACHER")까지
            //   축소 없이 들어가려면 그 두 요소(약 52pt)의 자리가 필요하고, 알람 순간에는 무엇이
            //   잘못됐는지가 단위보다 급하다(단위는 다른 3개 페이지와 로그가 계속 표시한다).
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                if let code = alarmCauseCode {
                    // 칩과 DECO 배지는 **배타**다 — 감압이 원인이면 칩 코드가 곧 배지가 할 말이다:
                    //   의무만 있으면 "DECO", 물속에서 천장보다 얕으면 "CEILING ↓"(빨강, 일반 DECO 칩보다
                    //   위 — AlarmCauseChipPolicy). 물 밖 증거가 있으면 다시 "DECO"다(수면에 올라온
                    //   다이버에게 재하강을 지시하지 않는다). 다른 원인(ASCENT/PPO₂)이면 그쪽이 더 급하다.
                    //   감압 상태 자체는 빨간 NDL 0(+삼각형)과 빨간 STOP AT 라벨·정지 카드가 계속 알리므로
                    //   배지가 잠시 빠져도 신호가 사라지지 않는다.
                    v5AlarmCauseChip(code)
                } else {
                    Text("DEPTH")
                        .font(.system(size: 11.5, weight: .heavy))
                        .foregroundColor(DiveColors.v5ReferenceBlue)
                    // v5 r (2026-05-29): 단위 라벨 대비 개선 (물속 ft↔m 혼동 방지) — 7→9pt, 밝게
                    Text(unitSettings.depthUnit.symbol)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(DiveColors.v5LabelGray)   // v1.1.7: 한 페이지 두 가지 단위 회색 통일
                    // v5 r (2026-05-29): deco 의무 시 수심 옆 DECO 배지 (정지 수심 도달 전엔 카드 대신 배지만 — 직상승 오해 방지)
                    if decoRequired && isDiving {
                        Text("DECO")
                            .font(.system(size: 9, weight: .heavy))   // v1.1.7: 8→9 (8pt 금지)
                            .foregroundColor(.white)
                            .kerning(0.5)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(DiveColors.v5AccentRed)
                            .clipShape(Capsule())
                    }
                }
                Spacer(minLength: 0)
            }
            // v1.1.7 (2026-09, 실기기 전 감사): **102pt**. 108은 판독부에 .padding(.leading, 6)이
            //   붙기 전의 값이다 — 그 패딩이 들어오면서 라벨 줄이 x 46에서 시작해 46+108 = 154로
            //   시스템 시계 영역(x 150~193)을 4pt 침범했다. 앱은 시계 위에 그릴 수 없으므로
            //   x 46+102 = 148에서 끊는다(알람 칩 최대 폭도 함께 102로 내려간다).
            .frame(width: 102, alignment: .leading)   // 시계 침범 방지 — x 46~148

            // v5 r (2026-05-28): alarm 활성 시 색상 변경 + 깜빡임 — banner 대체
            // v5 r (2026-05-29): alarmFlashing일 때만 TimelineView 사용 — 평상 다이빙 중
            //   상시 6fps 재렌더(배터리 낭비) 방지. 비-알람 시 정적 Text.
            if alarmFlashing {
                TimelineView(.animation(minimumInterval: 1.0 / 12.0)) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    // v1.1.7 (2026-09, 감사): 진폭 0.4~1.0 → **0.72~1.0**. 종전 저점은 #FF5156를
                    //   검정 대비 1.9:1까지 떨어뜨려, 매 주기의 절반 동안 화면에서 가장 큰 숫자가
                    //   대형 텍스트 최소 대비(3:1) 아래였다. 알람 순간에 값이 안 보이면 알람이 아니다.
                    //   깜빡임은 남기되(주의 환기) 값은 항상 읽히는 밝기 위에 둔다(저점 ≈ 4.3:1).
                    let phase = 0.86 + sin(t * 2 * .pi * 1.6) * 0.14
                    v5DepthNumberText.opacity(phase)
                }
            } else {
                v5DepthNumberText
            }

        }
    }

    /// v5 r (2026-05-28): alarm level 기반 DEPTH 색상 (V5 NEW의 banner 대체 신호)
    private var v5DepthAlarmColor: Color {
        switch alarmLevelRaw {
        case 2: return DiveColors.v5AccentRed   // critical
        case 1: return DiveColors.v5AccentOrange // warning
        default: return .white
        }
    }

    private func v5ReferenceMetric(
        label: String,
        unit: String?,
        value: String,
        labelColor: Color,
        valueColor: Color,
        valueFontSize: CGFloat,
        trailingSymbol: String? = nil,
        leadingSymbol: String? = nil,          // v1.1.7: 값 앞 마커(시안 TTS ▲)
        symbolColor: Color = DiveColors.v5AccentBlue
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                // v1.1.7 (2026-09, 시안 대조): 시안은 DEPTH·NDL·TTS 라벨이 모두 한 크기(≈11pt)다.
                //   빌드는 DEPTH만 11.5, 셀 라벨은 9였다 — 한 패널에 라벨 크기가 둘.
                Text(label)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(labelColor)
                Spacer(minLength: 0)
                if let unit {
                    Text(unit)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(DiveColors.v5LabelGray)
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                if let leadingSymbol {
                    Image(systemName: leadingSymbol)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(symbolColor)
                }
                Text(value)
                    .font(.system(size: valueFontSize, weight: .semibold))   // v1.1.7: heavy rounded → semibold 기본 SF
                    .foregroundColor(valueColor)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                if let trailingSymbol {
                    Image(systemName: trailingSymbol)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(symbolColor)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 8)
        // v1.1.7 (2026-09, 감사): 위 여백 2→0. 밴드 2는 y 101~165 = 64pt인데 프레임이 60pt라
        //   42pt 값(행높이 ≈50) + 라벨 13 + 간격 2 = 65가 들어가지 못해 **42와 38이 둘 다 ~36으로
        //   축소**됐다 — 시안의 NDL > TTS 위계가 화면에서 사라진 원인이다.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var v5ReferenceStopAt: some View {
        // v1.1.7 (2026-09, 레퍼런스 정합): 라벨 파랑, 정지 없으면 "--"(가짜 "15m / 2:00" 표시 금지),
        //   안전정지 중이면 카운트다운. 값 폰트 15.5 → 16.
        VStack(alignment: .leading, spacing: 5) {
            // v1.1.7 (레퍼런스 정합): 같은 패널의 NDL/TTS/ASC RATE와 동일한 영문 계기어. 현지화는 리스트 페이지가 담당.
            // v1.1.7 (2026-09, 시안 실측): STOP AT 라벨만 **흰색**이다(#F9F9F9). 히어로·변형3 두 패널이
            //   일치한다 — 나머지 계기 라벨(DEPTH/TTS/ASC RATE/GAS)은 파랑, NDL은 초록.
            Text("STOP AT")
                .font(.system(size: 9, weight: .heavy))
                // v2.0.1 (오너 피드백): 감압 정지가 이 칸에만 남으므로, 의무가 있는 동안 라벨을 빨강으로 올린다
                //   (종전 NDL 칸의 빨간 STOP 라벨이 하던 역할). 상태 술어 뒤에서만 — 평소에는 시안의 흰색.
                .foregroundColor(v5DecoPriority ? DiveColors.v5AccentRed : .white)
                .kerning(0.3)
            Text(v5ReferenceStopText)
                .font(.system(size: 17, weight: .regular))   // v1.1.7: 같은 밴드의 ASC RATE와 같은 크기(시안)
                // v2.0: 예정된 정지는 회색, 실제 진행 중인 정지는 흰색 — 색이 상태를 말한다.
                // v2.1 (2026-09-22, 전체 점검): 구간 밖에서 멈춘 안전정지는 주황(v5ReferenceStopValueColor).
                .foregroundColor(v5ReferenceStopValueColor)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.62)
        }
        .padding(.leading, 6)
        .padding(.trailing, 8)   // v1.1.7: 네 히어로 셀이 같은 콘텐츠 박스를 쓴다(세로 선과 8pt)
        .padding(.top, 6)   // v1.1.7: 밴드 46pt · 라벨 11 + 간격 5 + 값 19 = 35 → 위 6
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// 히어로·정지 페이지 공용 STOP 텍스트:
    /// 안전정지 카운트다운 > 감압 정지 "15m / 2:00" > **예정된 안전정지 "5m / 3:00"**.
    ///
    /// v2.0 (2026-09, 오너 요청): 평범한 무감압 다이빙에서 이 칸은 "--"였다. 감압이 걸리거나
    ///   안전정지가 시작되면 값이 생기지만, 그 두 상태에서는 격자 자체가 대형 안전정지 카드로
    ///   교체돼 이 칸이 화면에 없다 — 결과적으로 STOP AT은 실질적으로 한 번도 정보를 보여주지
    ///   않았다. 정지는 거의 모든 레크리에이션 다이빙에서 하게 되므로, 아직 시작 전이라면
    ///   **예정된 정지**를 보여주는 편이 빈 칸보다 낫다. 다만 '지금 정지하라'로 읽히면 안 되므로
    ///   색으로 구분한다(예정=회색, 실제=흰색 — v5ReferenceStopIsPlanned).
    /// v2.1 (2026-09-22, 전체 점검): 순서에 **멈춘 안전정지**가 들어간다 — 감압 정지 다음, 예정값 앞.
    ///   정지 중 6 m 아래로 가라앉으면(엔진 paused) 또는 3 m 위로 뜨면(카운트 동결) 카드가 사라지는데, 이 칸은 예정값
    ///   회색 '5m / 3:00'으로 떨어졌다. 엔진은 2:10을 들고 있고(30초 안에 복귀하지 않으면 3:00으로 리셋) V5에는
    ///   '5 m로 돌아가라'는 표시가 어디에도 없었다 — 수심 숫자만 원인 없이 주황이 됐다. 이제 이 칸이 실제 잔여를
    ///   주황으로 그린다(v5ReferenceStopValueColor). 클래식은 'RETURN TO 5M 2:10' 배너가 같은 말을 한다.
    var v5ReferenceStopText: String {
        if depthDerivedValuesUnavailable { return "--" }
        if isSafetyStopActive { return v5SafetyOrDecoStopText }
        if !v5StopAtText.isEmpty { return v5StopAtText }
        if let held = v5HeldSafetyStopSeconds { return v5StopText(depthMeters: plannedSafetyStopDepth, seconds: held) }
        return v5PlannedSafetyStopText
    }

    /// 지금 표시 중인 STOP 값이 '예정'인가(실제 진행 중이 아닌가) — 색 판정용.
    var v5ReferenceStopIsPlanned: Bool {
        !isSafetyStopActive && v5StopAtText.isEmpty && v5HeldSafetyStopSeconds == nil
    }

    /// v2.1 (2026-09-22, 전체 점검): STOP AT 값 색 — 한 판정을 히어로·페이지 2가 같이 쓴다.
    ///   멈춘 안전정지 = 주황(주의 토큰 — 이 상태 술어 뒤에서만), 예정 = 회색, 진행 중 = 흰색.
    var v5ReferenceStopValueColor: Color {
        if v5HeldSafetyStopSeconds != nil && !isSafetyStopActive && v5StopAtText.isEmpty {
            return Self.heldSafetyStopIsOutsideBand(depthMeters: depthMeters) ? DiveColors.v5AccentOrange : .white
        }
        return v5ReferenceStopIsPlanned ? DiveColors.v5LabelGray : .white
    }

    /// v2.1 (2026-09-22, 전체 점검): 구간 밖에서 멈춘 안전정지의 엔진 잔여 초 — 없으면 nil. heldSafetyStopSeconds 참조.
    ///   수심 파생값이 무효면(hold·복구 대기) 판단하지 않는다 — 그 수심(0으로 강제)으로 '구간 밖'을 말할 수 없다.
    var v5HeldSafetyStopSeconds: Int? {
        guard !depthDerivedValuesUnavailable else { return nil }
        return Self.heldSafetyStopSeconds(engineRemainingSeconds: safetyStopEngineRemainingSeconds,
                                   stopPending: safetyStopPlanned,
                                   stopCardShown: isSafetyStopActive,
                                   decoRequired: decoRequired,
                                   isDiving: isDiving,
                                   depthMeters: depthMeters)
    }

    /// 안전정지가 **시작된 뒤 정지 구간(3~6 m) 밖에서 멈춰 있는가** — 그렇다면 엔진이 들고 있는 잔여 초(순수 함수).
    ///
    /// - engineRemainingSeconds: `SafetyStopState.remainingSeconds` — counting·paused일 때만 > 0(대기·완료·불필요는 0).
    /// - stopPending: 요구됨 && 미완료(`safetyStopPlanned`). stopCardShown: 카운트다운/감압 카드가 떠 있다(`isSafetyStopActive`).
    /// - 감압 의무가 있으면 nil — 그때 STOP AT은 감압 정지를 말한다(엔진도 안전정지를 decoBlocked로 멈춘다).
    /// - 정지 구간 **안**이어도 잔여를 돌려준다(리뷰 반영 2026-09-22) — 엔진은 구간에 2틱 머물러야 카드를 켜므로, 종전처럼
    ///   구간 안에서 nil을 돌려주면 정지로 돌아온 직후 1~2초 동안 STOP AT이 예정값 '5m / 3:00'으로 튀었다.
    ///   '멈춤' 주황은 구간 **밖**에서만 칠한다(heldSafetyStopIsOutsideBand) — 구간 안은 재개 중이라 흰색.
    static func heldSafetyStopSeconds(engineRemainingSeconds: Int, stopPending: Bool, stopCardShown: Bool,
                                      decoRequired: Bool, isDiving: Bool, depthMeters: Double) -> Int? {
        guard isDiving, stopPending, !stopCardShown, !decoRequired, engineRemainingSeconds > 0 else { return nil }
        guard depthMeters.isFinite else { return nil }
        return engineRemainingSeconds
    }

    /// 멈춘 안전정지를 주의색으로 칠할 것인가 — 정지 구간(3~6 m) 밖일 때만.
    static func heldSafetyStopIsOutsideBand(depthMeters: Double) -> Bool {
        depthMeters.isFinite && !DiveThresholds.safetyStopDepthRange.contains(depthMeters)
    }

    /// v2.1 (2026-09-22, 전체 점검): 정지 수심 표기 — **정수**(피트 정수, 미터 정수). STOP AT의 모든 경로가 쓴다.
    ///   종전에는 예정·감압 값만 정수("5m / 3:00", "6m")였고, 정지가 시작되는 순간 같은 칸이 "5.0m / 2:59"로,
    ///   히어로 감압 카드가 "6.0 m"로 표기를 바꿨다(값은 같은데 형식이 튄다). v1.1.7 결정 그대로 정지 수심의
    ///   소수 자리는 정보가 없는 자릿수다.
    func v5StopDepthStr(_ meters: Double) -> String {
        let d = unitSettings.depthUnit == .feet ? UnitConversion.depthInFeet(fromMeters: meters) : meters
        return "\(Int(d.rounded()))"
    }

    /// "5m / 2:10" — 정지 수심(정수) + 남은 시간 m:ss.
    func v5StopText(depthMeters: Double, seconds: Int) -> String {
        let remain = max(0, seconds)
        return "\(v5StopDepthStr(depthMeters))\(unitSettings.depthUnit.symbol) / \(remain / 60):\(String(format: "%02d", remain % 60))"
    }

    /// 예정된 안전정지 — 설정된 정지 수심과 표준 3분. 다이빙 중이 아니면 빈 값.
    var v5PlannedSafetyStopText: String {
        guard isDiving, safetyStopPlanned else { return "--" }
        return v5StopText(depthMeters: plannedSafetyStopDepth, seconds: plannedSafetyStopSeconds)
    }

    /// 감압 의무 + 정지 정보 유효 — 히어로 STOP AT 라벨을 빨강으로 올리는 상태 술어.
    /// v2.0.1: 더 이상 NDL 칸을 STOP으로 바꾸지 않는다(정지 정보 중복 제거).
    var v5DecoPriority: Bool { decoRequired && isDiving && v5HasDecoStop }

    /// 수온 — 사용자 단위(화씨면 변환)로 표시. tempDisplay는 섭씨 Int.
    /// v2.0.1: 화면에 찍는 수온 — 센서 값이 아니면 '--'.
    var v5TempText: String { tempIsMeasured ? "\(v5TempValue)" : "--" }
    var v5TempValue: Int {
        unitSettings.temperatureUnit == .fahrenheit
            ? Int(UnitConversion.celsiusToFahrenheit(Double(tempDisplay)).rounded())
            : tempDisplay
    }

    /// 미터 값 → 사용자 단위 표시 문자열(심볼 제외). 피트=정수, 미터=0.1. raw-meter 표시 변환용.
    func v5DepthStr(_ meters: Double) -> String {
        if unitSettings.depthUnit == .feet {
            return String(format: "%.0f", UnitConversion.depthInFeet(fromMeters: meters))
        }
        return UnitConversion.decimal(meters, fractionDigits: 1)   // v1.1.4: 로케일 소수점 구분자
    }

    /// v5 k (2026-05-28): 안전정지/DECO 활성 시 메인 hero의 4 카드 자리에 inline 표시.
    /// 큰 글씨 (가독성 우선) + 카운트다운 + STOP 수심.
    /// v5 r (2026-05-29): 안전정지 색상 초록 → 주황 — 물속 시인성 개선 (사용자 요청).
    ///                    DECO는 빨강 유지 (위험도 차별화).
    var v5SafetyStopInlineCard: some View {
        let isDeco = decoRequired && isDiving && !showSafetyStopOverlayFlag
        let labelText = isDeco ? "label.deco_stop".localized : "label.safety_stop".localized
        let accent = isDeco ? DiveColors.v5AccentRed : DiveColors.v5AccentOrange

        // v5 r (2026-05-29): DECO일 때 아직 정지 수심에 도달 안 했으면(=하강/바텀) 상승 안내 표시
        let needsAscentToStop = isDeco && depthMeters > safetyStopDepth + 1.5

        return VStack(spacing: 5) {
            // v5 r (2026-05-29): 5m 수심 제거 + 라벨/카운트다운 대형화 (시인성 우선).
            // 안전정지 수심(보통 5m)은 다이버 상식 + 좌측 게이지로 확인 가능.
            // v5 r (2026-05-29): 라벨 앞 상태 아이콘 — 색맹/물속 글랜스에서 안전정지(○)와 DECO(△!) 변별
            HStack(spacing: 4) {
                Image(systemName: isDeco ? "exclamationmark.triangle.fill" : "pause.circle.fill")
                    .font(.system(size: 14, weight: .heavy))
                    .foregroundColor(accent)
                // v1.1.7 (2026-09, 일관성): 계기 표면은 SF Pro로 통일 — rounded는 이 카드에만 남아 있었다.
                Text(labelText)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(accent)
                    .kerning(1.0)
                    .lineLimit(1)
                    // v1.1.7 (2차 감사): 긴 로케일(pl "PRZYSTANEK BEZPIECZEŃSTWA" 25자, ru 22자)은 영어 대비
                    //   2배 이상이라 0.7 바닥(30% 축소)으로는 49mm에서 잘렸다 → 0.5로 낮춰 잘림 방지.
                    //   자간도 축소 시 함께 줄여 가독성 유지.
                    .minimumScaleFactor(0.5)
            }

            if isDeco {
                // v5 r (2026-05-29): 다단계 감압 명확화 — NEXT STOP(다음/가장깊은 정지 수심) +
                //   STOP(이 정지 시간) + TTS(총 수면도달 시간)를 분리 표시. 단일 정지 오해 방지.
                //   엔진(DecoEngine)은 다단계 스케줄(decoSchedule)을 계산하며, firstStopDepth는 가장 깊은(다음) 정지.
                // NEXT STOP — 다음 정지 수심 (상승 필요 시 ↑)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    if needsAscentToStop {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 17, weight: .heavy))
                            .foregroundColor(accent)
                    }
                    // v2.1 (2026-09-22, 전체 점검): STOP AT이 '6m'이라고 한 정지를 이 카드는 '6.0'으로 찍었다 — 정수 하나로.
                    Text(v5StopDepthStr(safetyStopDepth))
                        .font(.system(size: 32, weight: .semibold))
                        .foregroundColor(.white)
                        .monospacedDigit()
                    Text(unitSettings.depthUnit.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(DiveColors.v5LabelGray)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)

                // STOP(이 정지 시간) · TTS(총 수면도달 시간) — 다단계 감압 총량 인지
                HStack(spacing: 10) {
                    // v1.1.7 (2026-09, 일관성 점검): 라벨 7→9pt. 감압 카드는 앞서 올렸는데 이 카드가
                    //   남아 있었다 — STOP(이 정지)과 TTS(수면까지)를 가르는 바로 그 글자들이고,
                    //   CLAUDE.md의 8pt 하한은 마스크 너머 판독이 근거다. 값은 monospaced를 유지한다
                    //   (카운트다운이 초마다 흔들리지 않게 하는 것이 목적이라 계기 서체 규칙과 별개).
                    VStack(spacing: 0) {
                        Text("STOP")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundColor(DiveColors.v5LabelGray)
                            .kerning(0.5)
                        Text(v5SafetyCountdownText)
                            .font(.system(size: 16, weight: .semibold, design: .monospaced))
                            .foregroundColor(accent)
                            .monospacedDigit()
                    }
                    Rectangle().fill(DiveColors.v5ReferenceRule).frame(width: 0.7, height: 24)   // v1.1.7: 공용 규칙선 토큰
                    VStack(spacing: 0) {
                        Text("TTS")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundColor(DiveColors.v5LabelGray)
                            .kerning(0.5)
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text(v5TTSText)
                                .font(.system(size: 16, weight: .semibold, design: .monospaced))
                                .foregroundColor(v5TTSValueColor)   // v1.1.7: 이 화면 유일한 cyan 누출 제거(수심 상실 래치면 중립 회색)
                                .monospacedDigit()
                            Text("min")
                                .font(.system(size: 9, weight: .medium))
                                .foregroundColor(DiveColors.v5LabelGray)
                        }
                    }
                }
            } else {
                // 안전정지: 큰 카운트다운 (수심 생략 — 항상 5m)
                Text(v5SafetyCountdownText)
                    .font(.system(size: 46, weight: .semibold))
                    .foregroundColor(accent)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }

            // v5 p (2026-05-28): 안전정지/DECO 시점에도 ASC RATE 가시 — 안전 비판적 시점
            HStack(spacing: 4) {
                Text("ASC")
                    .font(.system(size: 9, weight: .heavy))   // v1.1.7: 8→9 (마스크 너머 가독 하한)
                    .foregroundColor(DiveColors.v5LabelGray)
                    .kerning(0.5)
                Text(v5AscentReferenceValueText)
                    .font(.system(size: 13, weight: .heavy, design: .monospaced))
                    .foregroundColor(v5AscentColor)
                    .monospacedDigit()
                Text(unitSettings.depthUnit.symbol + "/min")
                    .font(.system(size: 9, weight: .medium))   // v1.1.7: 8→9
                    .foregroundColor(DiveColors.v5LabelGray)
                if let sym = v5AscentSymbol {
                    Image(systemName: sym)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(v5AscentColor)
                }
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 4)
        // v1.1.7 (2026-09, 감사): **채워진 둥근 타일을 걷어냈다.** 오너가 거부한 바로 그 형태이고,
        //   이 카드는 isSafetyStopActive = showSafetyStopOverlay || decoStopActive 로 감압 정지 중에도
        //   뜨므로, 감압 히어로를 격자로 되돌린 작업이 이 경로에서 무효화되고 있었다.
        //   강조는 면이 아니라 **글자 크기와 상태색**이 맡는다(라벨 17pt + 카운트다운 46pt + accent).
        //   밴드 경계 헤어라인은 호출부(v5ReferenceMainContent)가 그린다.
        //   ⚠️ v2.0 (감사) 이전까지 이 줄은 사실이 아니었다 — 격자 전체가 else 분기에 있어
        //   이 카드가 뜨는 동안 y101/y215까지 사라졌다. 이제 v5ReferenceBandEdges가 분기 밖에서 그린다.
    }

    /// MM:SS 카운트다운 텍스트
    var v5SafetyCountdownText: String {
        let remain = max(0, safetyStopRemainingSeconds)
        let m = remain / 60
        let s = remain % 60
        return "\(m):\(String(format: "%02d", s))"
    }

    /// showSafetyStopOverlayFlag 대용 — isSafetyStopActive는 안전정지+DECO 둘 다 true.
    /// DECO 판별: decoRequired (외부 prop) 사용.
    var showSafetyStopOverlayFlag: Bool {
        // SafetyStop와 Deco 둘 다 isSafetyStopActive 트리거하지만 decoRequired로 구분
        !decoRequired
    }

    private var v5ReferenceAscRate: some View {
        // v1.1.7 (2026-09, 레퍼런스 정합): 라벨 파랑 "ASC RATE". 값은 분당 정수(m/min·ft/min) —
        //   시안의 m/s 소수 1자리는 알람 밴드 9/12/15 m/min을 한 값으로 뭉갠다(v5AscentReferenceValueText 참조).
        //   색 임계(9/12 m/min raw)와 화살표는 불변.
        VStack(alignment: .leading, spacing: 4) {
            Text("ASC RATE")
                .font(.system(size: 9, weight: .heavy))
                .foregroundColor(DiveColors.v5ReferenceBlue)
                .kerning(0.3)

            // v2.1 (2026-09-22): 3자리 값(피트는 100 ft/min = 30.5 m/min부터)에서 단위가 `ft/m…`로 잘렸다 — v1.1.7의
            //   lineLimit(1) + minimumScaleFactor는 줄바꿈을 잘림으로 바꿨을 뿐이다. 글자 크기 단계를 자릿수로 직접 정하고
            //   (V5AscentReadout.heroFit) 값은 fixedSize로 고정한다: 폭이 모자라도 숫자는 줄지도 잘리지도 않는다.
            let fit = V5AscentReadout.heroFit(valueText: v5AscentReferenceValueText)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                // v1.1.5 (2026-07): 주의(>9)/위험(>12) 시 색 신호 — 클래식과 동일 임계. 정상대는 흰색 유지.
                Text(v5AscentReferenceValueText)
                    .font(.system(size: fit.value, weight: .regular))   // v1.1.7: 20→17, STOP AT과 동일(시안은 한 밴드 한 크기)
                    .foregroundColor(v5AscentReadoutColor())
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .layoutPriority(2)
                Text(v5AscentReferenceUnit)
                    .font(.system(size: fit.unit, weight: .medium))
                    .foregroundColor(DiveColors.v5LabelGray)
                    .lineLimit(1)
                    .fixedSize()
                    .layoutPriority(1)
                if let sym = v5AscentSymbol {
                    // v1.1.7: 시안의 방향 화살표는 숫자와 거의 같은 높이다(빌드는 0.72배로 작았다).
                    Image(systemName: sym)
                        .font(.system(size: fit.arrow, weight: .semibold))
                        .foregroundColor(v5AscentReadoutColor())
                        .fixedSize()
                }
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 8)   // v1.1.7: 네 히어로 셀이 같은 콘텐츠 박스를 쓴다(세로 선과 8pt)
        .padding(.top, 6)   // v1.1.7: 밴드 46pt · 라벨 11 + 간격 4 + 값 24 = 39 → 위 6
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// 히어로 하단 바 — 2.2 (lane D, ★5 리뷰 요청): 사용자가 고른 3칸(`displayConfig.technicalBarSlots`).
    ///
    /// 기본값은 종전 바 그대로다: 수온(온도계) · 경과시간(스톱워치) · 가스. 같은 HStack(spacing: 3) 구조,
    ///   같은 9pt 글리프, 같은 12.5/13pt 값, 마지막 칸의 같은 10pt 코너 여백 — 평상시 배율은 1이라 픽셀이 같다.
    ///   이 바만 바뀐다. 안전 격자(수심·NDL·TTS·STOP AT·ASC RATE·알람 칩·감압 상태)는 구성과 무관하게 그대로다.
    ///
    /// **경과시간은 이 바에서 빠지지 않는다 — 사용자는 자리만 고른다** (레인 D 리뷰 차단 사유 수정, 2026-09-26).
    ///   테크니컬 다이브 페이지에서 경과시간(바텀타임)을 그리는 곳은 이 바 하나뿐이다. 페이지 3 정보 목록은
    ///   DEPTH·MAX·NDL·TTS·ASC RATE·TEMP·GAS 7행이고 TIME 행이 없으며, `diveTime`을 읽는 다른 곳은 클래식 전용
    ///   `valueFor`뿐이다. 그래서 바에서 빼면 다이빙 중 바텀타임이 화면 어디에도 없다. 바텀타임은 물속 결정(턴 압력,
    ///   버디 체크, 가스 계획)의 입력이고 다이버가 이미 보고 있는 이 히어로에 있어야 한다(v2.0 사용성 감사).
    ///   `TechnicalBarSlot.normalized`가 경과시간을 정확히 한 번 넣고(없으면 가운데 → 첫 빈칸 → 가운데 덮기),
    ///   아이폰 설정 화면은 그 칸을 잠긴 줄로 보여 준다. 레인 D 첫 버전은 이 칸을 뺄 수 있게 두고 "정보 페이지에서
    ///   볼 수 있다"고 안내했는데, 사실이 아니었다. TechnicalBarSlotTests가 규칙(모델·화면)과
    ///   'V5에서 `diveTime`을 읽는 곳은 이 바뿐'이라는 사실을 함께 고정한다 — 다른 페이지에 TIME을 더하면 거기서 깨진다.
    ///
    /// v2.0 (감사): 폭 예산 — 프레임 160pt에서 왼쪽 패딩 6을 빼면 154pt. 종전에는 칸마다 minimumScaleFactor를 달아
    ///   넘칠 때 어느 칸이 줄지 SwiftUI가 정했다. 이제 `TechnicalBarLayout.valueScale`이 세 칸 값 글꼴을 같은 배율로
    ///   줄이고(바닥 0.7 = 8.75pt, 종전과 같은 바닥) 값은 fixedSize라 잘리지 않는다. 모든 선택지 × 14개 로케일 ×
    ///   미터/피트의 최악값이 바닥 배율 안에 들어간다는 것은 TechnicalBarSlotTests가 워치 UIFont로 잰다.
    ///
    /// 2.2 (오너 결정 2026-09-27 §4): MAX/AVG가 단위를 싣고 나서는 가장 넓은 조합이 154pt를 넘을 수 있어, 폭 맞춤이 세 단계다
    ///   (`TechnicalBarLayout.fit` — 평상시 → 좁힘(왼쪽 여백 0, 칸 사이 최소 4pt) → MAX·AVG가 이웃이면 단위 공유, 사이에
    ///   경과시간이 있으면 경과시간 글리프 생략(수심 값마다 자기 단위 — lane watchui 리뷰)). 왼쪽 여백도 이 바가
    ///   정한다(평상시 6 = 셀과 같은 x 46). 기본 3칸은 평상시 단계·배율 1이라 종전 바와 같은 그림이다.
    var v5ReferenceBottomBar: some View {   // 2.2 (lane D): 테스트가 ImageRenderer로 실제 폭을 잰다(비공개 해제)
        let fit = TechnicalBarLayout.fit(v5BarItems, measure: .uiKit)
        let items = TechnicalBarLayout.renderedItems(v5BarItems, fit: fit)
        let scale = fit.scale
        return HStack(spacing: fit.barSpacing) {
            if let first = items[0] { v5BarSlot(first, scale: scale) }
            Spacer(minLength: 0)
            if let middle = items[1] { v5BarSlot(middle, scale: scale) }
            Spacer(minLength: 0)
            if let last = items[2] {
                v5BarSlot(last, scale: scale)
                    // v2.0 (오너 보고): 울트라에서 "AIR"의 R이 잘렸다. 이 바는 y 218~236으로
                    //   **우하단 곡면 컷**에 가장 가까운 행이다 — 같은 x라도 위쪽 ASC RATE 행(y≈200)은
                    //   멀쩡하다. 캔버스는 205pt 기준이지만 울트라 3 화면은 211pt라 좌상단 정렬로 그려진
                    //   콘텐츠의 오른쪽 끝(x 200 → 실제 204.8pt)이 화면 가장자리 6pt 안쪽까지 나간다.
                    //   마지막 칸(종전 가스 라벨)만 코너에서 당긴다(바 풋프린트·헤어라인 정렬은 그대로).
                    .padding(.trailing, TechnicalBarLayout.trailingInset)
            }
        }
        // 마지막 칸이 비면 가운데 칸이 코너까지 밀릴 수 있다 — 같은 여백을 바 쪽에 둔다.
        .padding(.trailing, items[2] == nil ? TechnicalBarLayout.trailingInset : 0)
        // 평상시 6(셀과 같은 x 46), 좁힘 단계 0(격자 선의 시작 x 40).
        .padding(.leading, fit.leadingInset)
    }

    /// 하단 바 3칸(`nil` = 비움) — 구성 정규화 후 각 칸의 값 문자열.
    var v5BarItems: [TechnicalBarLayout.Item?] {
        TechnicalBarLayout.items(slots: displayConfig.technicalBarSlots,
                                 depthUnitSymbol: unitSettings.depthUnit.symbol, value: v5BarValue)
    }

    /// 하단 바 한 칸의 값. 수온은 센서 값이 아니면 '--'(24 °C 앵커를 계기에 찍지 않는다 — v2.0.1 F059·F080).
    func v5BarValue(_ slot: TechnicalBarSlot) -> String {
        switch slot {
        case .waterTemp: return tempIsMeasured ? "\(v5TempValue)\(unitSettings.temperatureUnit.symbol)" : "--"
        case .diveTime:  return diveTime
        case .gasMix:    return v5GasLabelText
        // 수심 두 칸은 기록된 값(최대·평균)이라 센서 상실 hold 중에도 참이다 — 정보 목록의 MAX 행과 같다.
        //   2.2 (오너 결정 2026-09-27 §4): 단위를 생략하지 않는다 — 'MAX 31.2m', 'AVG 18.4m'(피트면 ft). 숫자는 여기서,
        //   단위 기호는 칸의 `unit`(TechnicalBarLayout.items의 depthUnitSymbol)으로 작은 회색 9pt로 붙는다. 세 칸 최악 조합이
        //   8.75pt 바닥 안에 드는지는 단위까지 넣어 TechnicalBarSlotTests가 잰다.
        case .maxDepth:  return v5DepthStr(maxDepth)
        case .avgDepth:  return v5DepthStr(avgDepth)
        case .heartRate: return Self.classicHeartRateText(heartRate)
        // 2.2 (오너 결정 §2): HDG — 이 화면은 CompassManager를 관찰하지 않는다(30 Hz가 8,000줄 body를 다시 그린다).
        //   여기 값은 폭 맞춤용 표본이고, 라이브 방위는 V5BarHeadingCell(HDG 칸만의 관찰자)이 그린다.
        case .heading:   return TechnicalBarSlot.headingWidthSample
        case .none:      return ""
        }
    }

    @ViewBuilder
    private func v5BarSlot(_ item: TechnicalBarLayout.Item, scale: CGFloat) -> some View {
        if item.slot == .heading {
            // 2.2 (오너 결정 §2): HDG 칸은 자기 관찰자(V5BarHeadingCell)가 그린다 — 값 칸 폭은 표본 폭으로 고정해
            //   방위가 바뀌거나 '--'가 돼도 이웃 칸이 흔들리지 않는다(폭 맞춤이 잰 폭과 그린 폭이 같다).
            V5BarHeadingCell(compassManager: compassManager,
                             markerColor: v5BarColor(item.slot.markerTone),
                             valueFont: v5BarValueFont(item.slot.valueStyle, scale: scale),
                             valueWidth: TechnicalBarLayout.valueWidth(item, scale: scale, measure: .uiKit))
        } else {
            v5BarStandardSlot(item, scale: scale)
        }
    }

    /// 표식 + 값(+ 단위) 칸 — HDG를 뺀 모든 칸.
    @ViewBuilder
    private func v5BarStandardSlot(_ item: TechnicalBarLayout.Item, scale: CGFloat) -> some View {
        let style = item.slot.valueStyle
        HStack(spacing: TechnicalBarLayout.spacing) {
            // 2.2 (lane watchui 리뷰): 표식은 칸이 정한다(`item.marker`) — 폭 맞춤 3b단계에서 경과시간 글리프를 뗀다.
            switch item.marker {
            case .symbol(let name):
                Image(systemName: name)
                    .font(.system(size: TechnicalBarLayout.markerSize, weight: .bold))
                    .foregroundColor(v5BarColor(item.slot.markerTone))
            case .code(let code):
                Text(code)
                    .font(.system(size: TechnicalBarLayout.markerSize, weight: .heavy))
                    .foregroundColor(v5BarColor(item.slot.markerTone))
                    .lineLimit(1)
                    .fixedSize()
            case .none:
                EmptyView()
            }
            HStack(alignment: .firstTextBaseline, spacing: TechnicalBarLayout.unitSpacing) {
                Text(item.value)
                    .font(v5BarValueFont(style, scale: scale))
                    .foregroundColor(v5BarValueColor(item.slot))
                    .lineLimit(1)
                    .fixedSize()   // 폭은 valueScale이 보장한다 — 잘리거나 줄어드는 쪽이 숫자가 되지 않게
                // 2.2 (오너 결정 §4): MAX/AVG 단위 — 히어로 단위와 같은 작은 회색, 배율 없음.
                if let unit = item.unit {
                    Text(unit)
                        .font(.system(size: TechnicalBarLayout.unitSize, weight: .semibold))
                        .foregroundColor(DiveColors.v5LabelGray)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(v5BarA11yLabel(item.slot)))
        .accessibilityValue(Text(v5BarA11yValue(item)))
    }

    private func v5BarColor(_ tone: TechnicalBarTone) -> Color {
        switch tone {
        case .blueLight: return DiveColors.v5ReferenceBlueLight   // v1.1.7: 시안은 온도계 글리프를 연파랑으로 칠한다
        case .gray:      return DiveColors.v5LabelGray
        case .blue:      return DiveColors.v5ReferenceBlue
        case .white:     return .white
        case .gas:       return DiveColors.v5ReferenceGas         // v1.1.7: 시안 실측 #92BFE0 — TTS 값보다 어둡다
        }
    }

    private func v5BarValueColor(_ slot: TechnicalBarSlot) -> Color {
        v5BarColor(slot.valueTone)   // 2.2: 상태 색을 받는 칸(GTR 예비압 이하)은 바에서 빠졌다
    }

    /// 값 글꼴 — 계기 값은 고정폭 숫자(종전 .monospacedDigit()), 가스 라벨은 비례폭(종전과 같다).
    private func v5BarValueFont(_ style: TechnicalBarValueStyle, scale: CGFloat) -> Font {
        let base = Font.system(size: style.size * scale, weight: v5BarFontWeight(style.weight))
        return style.monospacedDigits ? base.monospacedDigit() : base
    }

    private func v5BarFontWeight(_ weight: TechnicalBarWeight) -> Font.Weight {
        switch weight {
        case .regular:  return .regular
        case .semibold: return .semibold
        case .bold:     return .bold
        case .heavy:    return .heavy
        }
    }

    /// VoiceOver — 코드(MAX·AVG·HDG)는 약어라 낭독용 문장을 쓴다.
    func v5BarA11yLabel(_ slot: TechnicalBarSlot) -> String {
        switch slot {
        case .waterTemp: return "a11y.water_temp".localized
        case .diveTime:  return "a11y.dive_time".localized
        case .gasMix:    return "a11y.bar.gas_mix".localized
        case .maxDepth:  return "a11y.max_depth".localized
        case .avgDepth:  return "a11y.bar.avg_depth".localized
        case .heartRate: return "a11y.heart_rate".localized
        case .heading:   return "label.compass".localized   // 라이브 값은 V5BarHeadingCell이 읽는다
        case .none:      return ""
        }
    }

    func v5BarA11yValue(_ item: TechnicalBarLayout.Item) -> String {
        switch item.slot {
        case .maxDepth, .avgDepth:
            return "\(item.value) \(unitSettings.depthUnit.symbol)"
        case .heartRate:
            return item.value == "--" ? item.value : "\(item.value) bpm"
        case .heading:
            return ""   // HDG 칸은 V5BarHeadingCell이 자기 VoiceOver 값을 읽는다(라이브 방위 · 무효면 compass.unavailable)
        default:
            return item.value
        }
    }








    /// 공통 — STOP AT / ASC RATE 그리드 (override 시 그 자리)
    @ViewBuilder



    // MARK: - v5 sections



    // MARK: - v5 computed helpers

    /// TTS (Time to Surface) 간이 계산.
    /// v5 r (2026-05-29): firstStopMinutes 이중 계산 제거.
    /// v1.2 (2026-06 audit fix P2): 감압 의무가 있을 때 상승 이동시간 이중 계산 제거.
    ///   computeDecoSchedule의 반환값(decoStopMinutes = decoTotalMinutes)은 이미
    ///     현재 수심 → 가장 깊은 정지 이동시간 + 정지간 이동시간 + 각 정지 대기시간
    ///   을 모두 포함한다(DecoEngine.swift L482·490 travelMinutes 누적). 단, 마지막 3 m 정지 →
    ///   수면(0 m) 구간만 빠져 있다. 기존 코드는 여기에 ceil(depth/9)(현재 수심에서 수면까지의
    ///   전체 상승시간)를 통째로 더해 정지를 거치는 이동시간을 두 번 셈 → TTS 과대표시.
    ///   • 감압 중(decoTotalMinutes > 0): decoTotalMinutes + 마지막 3 m → 수면 상승(ceil(3/9)=1분).
    ///   • 무감압(직상승): 현재 수심 → 수면 직상승 ceil(depth/9)만.
    /// TTS는 표시 전용(엔진에 되먹임 없음)이며, 이 값은 과대표시를 실제값으로 바로잡는 것.
    /// v5 extension(swipe cards)에서도 사용 — internal 접근
    var v5ComputedTTS: Int {
        if decoTotalMinutes > 0 {
            // 마지막 정지(3 m) → 수면 상승만 추가 — 그 위 이동시간은 decoTotalMinutes에 이미 포함.
            return decoTotalMinutes + Int(ceil(3.0 / DecoEngine.ttsTravelRateMpm))
        }
        // v2.0.1 (감사): 이동 속도를 DecoEngine과 같은 상수로 — 엔진은 9.0이 CAUTION 임계라 낙관적이라며
        //   8.0으로 바꿨는데 이 표시식만 9.0에 남아 무감압 구간 TTS가 엔진보다 짧게 보였다.
        return Int(ceil(max(0, depthMeters) / DecoEngine.ttsTravelRateMpm))
    }

    /// v1.2 (2026-06 out-of-range 40m): 측정 경계(40m) 이상이면 NDL/감압 표시는 동결 수심 기반의
    ///   근사치라 신뢰 불가 — depthMeters(기존 prop)만으로 화면 내에서 판정(새 파라미터/호출부 변경 없음).
    ///   DEPTH_LIMIT critical 알람이 '즉시 상승'을 별도로 신호함.
    var v5DepthOutOfRange: Bool { depthMeters >= DiveThresholds.sensorMaxDepthHardLimit }
    /// v2.0.1: 화면에 찍는 TTS — 수심 파생값이 무효(센서 상실 hold)면 '--'.
    var v5TTSText: String { ndlTtsTextUnavailable ? "--" : "\(v5ComputedTTS)" }
    /// TTS 값 색 — 시안의 옅은 파랑. 수심 상실 래치면 중립 회색.
    var v5TTSValueColor: Color { decoReadingsInvalid ? Self.invalidDecoValueColor : DiveColors.v5ReferenceBlueLight }
    /// 리스트 페이지 TTS 값 색 — 시안은 흰색. 수심 상실 래치면 중립 회색.
    var v5TTSListColor: Color { decoReadingsInvalid ? Self.invalidDecoValueColor : .white }

    /// v2.1 (2026-09-22, 전체 점검): 페이지 2 STOP AT 밴드의 다단계 총량 문구 — 같은 페이지 TTS 칸과 **같은 값**.
    ///   종전에는 decoTotalMinutes를 그대로 넣어 'Total 11 min to surface' 옆 TTS가 12였다. decoTotalMinutes는
    ///   마지막 3 m → 수면 구간을 빼고 있고(v5ComputedTTS 주석), 문구는 '수면까지'라고 말하므로 그 값이 곧 TTS다.
    ///   한 화면에서 한 양은 한 값이다. 표시 조건(감압 의무 + 첫 정지보다 긴 총량 = 뒤에 정지·이동이 더 있다)은 그대로.
    var v5DecoTotalLineText: String? {
        guard decoRequired && isDiving && decoTotalMinutes > firstStopMinutes else { return nil }
        // 수면까지의 총량은 TTS다 — 수심 상실 래치면 이 문구의 숫자도 무효라 줄을 그리지 않는다(정지는 STOP AT이 말한다).
        guard !ndlTtsTextUnavailable else { return nil }
        return String(format: "deco.total_fmt".localized, v5ComputedTTS)
    }
    /// v1.2 (2026-06 out-of-range 40m): 범위 밖이면 값 앞에 '~' 접두(근사 표시) — 텍스트 내용만 변경.
    ///   모든 소비처(L313/L416/L1032/L1155/L1239)는 lineLimit(1)+minimumScaleFactor로 폭을 흡수하므로
    ///   프레임/위치/크기 불변(워치 수중화면 레이아웃 불가침 준수). ∞(무제한)는 접두 미적용.
    var v5NdlText: String {
        if ndlTtsTextUnavailable { return "--" }
        let base = shownNdl >= 99 ? "∞" : "\(shownNdl)"
        return (v5DepthOutOfRange && shownNdl < 99) ? "~" + base : base
    }
    /// v5 r (2026-05-29): 3단계 — 색맹/저조도 대비 위해 밝기 단조 증가 + 중간(주황) 단계 추가.
    /// v1.2 (2026-06 out-of-range 40m): 범위 밖이면 경고색(주황)으로 표시 — 근사/비신뢰 신호(색상만 변경, 채도/다크모드 색 정의 불변).
    var v5NdlColor: Color {
        if decoReadingsInvalid { return Self.invalidDecoValueColor }
        // v1.1.7 (2026-09, 감사): 위험 임계를 범위 초과보다 먼저 — v5ReferenceNdlColor와 동일 정정.
        guard shownNdl < 99 else { return v5DepthOutOfRange ? DiveColors.v5AccentOrange : DiveColors.v5AccentGreen }
        if shownNdl < DiveThresholds.ndlColorDangerMinutes { return DiveColors.v5AccentRed }
        if v5DepthOutOfRange { return DiveColors.v5AccentOrange }
        // v1.1.5 (2026-07): 클래식 레이아웃과 NDL 색 기준 통일 — DiveThresholds 단일 소스(20/10).
        //   이전 V5 전용 10/5에서 상향(더 이른 경고). 레이아웃 전환 시 같은 NDL이 다른 위험색으로 보이던
        //   불일치 제거. 경고 심볼(v5NdlWarningSymbol)도 동일 위험 임계로 맞춤.
        if shownNdl < DiveThresholds.ndlColorWarnMinutes  { return DiveColors.v5AccentOrange }
        return DiveColors.v5AccentGreen
    }
    /// v5 r (2026-05-29): 색 외 redundancy — NDL 임박 시 경고 아이콘(적록색맹 대비).
    /// v1.1.5 (2026-07): 위험색(빨강) 임계와 동일하게 맞춤 — DiveThresholds 단일 소스.
    var v5NdlWarningSymbol: String? {
        // 숨긴 값에서 파생한 경고 삼각형은 그리지 않는다(수심 상실 래치).
        if decoReadingsInvalid { return nil }
        return (shownNdl < DiveThresholds.ndlColorDangerMinutes && shownNdl < 99) ? "exclamationmark.triangle.fill" : nil
    }

    var v5HasDecoStop: Bool { firstStopDepth > 0 && firstStopMinutes > 0 }
    var v5StopAtText: String {
        guard v5HasDecoStop else { return "" }
        // "15m / 2:00" 형식. v1.1.7 (2026-09): 정지 수심은 **정수**로 — 감압 정지는 항상 3 m 배수라
        //   소수 자리("9.0m")는 정보가 없는 자릿수이고 시안도 정수("15m")다. 폭도 그만큼 아낀다.
        // v2.1: 정수 표기는 v5StopDepthStr 하나 — 진행 중 정지·감압 카드도 같은 함수를 쓴다.
        return "\(v5StopDepthStr(firstStopDepth))\(unitSettings.depthUnit.symbol) / \(firstStopMinutes):00"
    }

    /// v5 j (2026-05-28): 안전정지 활성 시 실시간 카운트다운, 아니면 감압 정지 표시
    /// v2.1 (2026-09-22, 전체 점검): 진행 중 정지의 수심도 정수 — 종전 v5DepthStr(미터 소수 1자리)라 정지가 시작되는
    ///   순간 회색 '5m / 3:00'이 흰색 '5.0m / 2:59'로 형식을 바꿨다.
    var v5SafetyOrDecoStopText: String {
        if isSafetyStopActive {
            return v5StopText(depthMeters: safetyStopDepth, seconds: safetyStopRemainingSeconds)
        }
        return v5StopAtText.isEmpty ? "15m / 2:00" : v5StopAtText
    }

    var v5AscentColor: Color {
        // v5 r (2026-05-29): DEPTH 알람색(AlarmEngine warning 9 / critical 12 m/min)과 임계 일치 —
        //   ASC 숫자색과 DEPTH 색이 같은 위험도를 말하도록. >12 빨강, >9 주황, 그 외 파랑.
        // v1.1.5 (2026-07): 임계값을 DiveThresholds 단일 소스로 이관(클래식과 공유).
        // v1.1.7 (2026-09): v5AscentReadoutColor와 같은 정정 — 하강은 경고색을 쓰지 않는다.
        //   AlarmEngine은 상승에만 발화하므로, 감압/안전정지 카드에서 잠깐 내려갈 때 빨간 ASC 숫자는
        //   울리지 않은 경보를 시사한다.
        // v1.1.7 (2026-09, 감사): 정상대 색을 cyan(#16C7D9)에서 흰색으로 — v5AscentReadoutColor와 동일.
        //   이 화면의 파랑은 전부 205~207° 계열인데 cyan만 187°라 카드에서 튀었다.
        guard v5EffectiveAscentRateMps < -0.005 else { return .white }
        let r = abs(v5EffectiveAscentRateMpm)
        if r > DiveThresholds.ascentColorCriticalMpm { return DiveColors.v5AccentRed }
        if r > DiveThresholds.ascentColorWarnMpm { return DiveColors.v5AccentOrange }
        return .white
    }

    /// v1.1.5 (2026-07): V5 주 다이빙 화면 상승속도 판독부 색 — 클래식(classicAscentColor)·AlarmEngine과
    ///   동일 임계(DiveThresholds 9/12). 기존엔 흰색 하드코딩이라 주의대(9~12 m/min)에서 화면상 아무 시각
    ///   신호가 없었고(=DEPTH색·원인칩도 caution엔 미발화), 같은 상승을 클래식 레이아웃은 주황으로 표시해
    ///   사용자가 레이아웃을 바꾸면 위험 신호가 달라지는 불일치였다. NDL 색 통일과 동일한 결함 클래스.
    ///   정상대(≤9)는 기존 흰색을 그대로 유지 → 수중화면 기본 룩/레이아웃 불변(불가침 원칙 준수).
    ///   임계는 표시 단위가 아닌 m/min raw(v5EffectiveAscentRateMpm) 기준 — v5AscentColor와 동일.
    ///   v1.1.7 (2026-09, 리뷰 정정): 판정에서 abs()를 뺐다 — 하강도 절댓값이 크면 빨강이 되어,
    ///   AlarmEngine이 **상승에만** 내는 경보가 켜진 것처럼 보였다(하강 37 m/min이 빨강). 셰브런 색
    ///   (v5AscentChevronColor)은 이미 상승 한정이라 히어로·리스트·셰브런이 서로 어긋나기도 했다.
    private func v5AscentReadoutColor(normal: Color = .white) -> Color {
        // v2.0.2 (2026-09): 클래식(classicAscentColor)과 **같은 한 줄**. v5AscentReferenceValueText가
        //   이미 '--'인데 색은 멈춘 rate로 계속 칠해져, 두 레이아웃 중 한쪽만 정직해지는 상황을 막는다.
        if ascentReadoutUnavailable { return normal }
        guard v5EffectiveAscentRateMps < -0.005 else { return normal }   // 상승 중에만 경고색
        let r = abs(v5EffectiveAscentRateMpm)
        if r > DiveThresholds.ascentColorCriticalMpm { return DiveColors.v5AccentRed }
        if r > DiveThresholds.ascentColorWarnMpm { return DiveColors.v5AccentOrange }
        return normal
    }
    /// 센서 파이프라인 값(ascentRateMps) 우선 — 신뢰도 높음. 디버그 등으로 외부가 ~0일 때만
    /// 화면 변화 기반 자체 계산(v5LocalAscent)으로 폴백(화살표/표시 유지).
    /// (이전: max(abs) → 화면 변화값이 센서값을 덮을 수 있었음.)
    /// v2.1 (2026-09-22): 폴백은 **최근에 갱신됐을 때만** 쓴다(V5AscentReadout 머리말). 종전에는 수심이 멈추면
    ///   (수면의 0.0 m 등) 마지막 자체 계산값에 고정돼, 멈춘 다이버에게 0이 아닌 속도·화살표·경고색을 계속 그렸다.
    var v5EffectiveAscentRateMps: Double {
        V5AscentReadout.effectiveRateMps(engineMps: ascentRateMps,
                                         localMps: v5LocalAscent.rateMps,
                                         localAgeSec: v5LocalAscent.age(at: Date()),
                                         localAllowed: localAscentFallbackAllowed)
    }

    /// v5 r (2026-05-29): 다이빙 업계 표준 단위 m/min (= m/s × 60). 색/임계 판정용(물리 임계 9/12 m/min).
    var v5EffectiveAscentRateMpm: Double {
        v5EffectiveAscentRateMps * 60.0
    }

    /// 표시용 상승속도 — 사용자 단위(m/min 또는 ft/min). 숫자 표시 전용(색/임계는 m/min 기준).
    var v5AscentDisplayValue: Double {
        ascentInDisplayUnit(v5EffectiveAscentRateMpm)
    }

    /// m/min 값을 사용자 단위(ft/min면 ×3.28084)로 — 표시 전용(색/임계는 m/min raw 유지).
    func ascentInDisplayUnit(_ mpm: Double) -> Double {
        unitSettings.depthUnit == .feet ? mpm * 3.28084 : mpm
    }

    var v5AscentSymbol: String? {
        // v2.1 (2026-09-22): 값이 '--'이면 방향도 그리지 않는다 — 클래식(classicAscentSymbol)과 같은 규칙.
        //   '--' 옆의 ↑는 측정되지 않은 방향을 진술한다.
        if ascentReadoutUnavailable { return nil }
        let r = v5EffectiveAscentRateMps
        if r < -0.005 { return "arrow.up" }      // 상승 중 (depth 감소)
        if r > 0.005 { return "arrow.down" }     // 하강 중 (depth 증가)
        return nil
    }

    var v5GasLabelText: String {
        tankConfig.tankType == .air ? "AIR" : "EAN\(tankConfig.oxygenPercent)"
    }

    /// 현재 페이지에 해당하는 하단 카드 콘텐츠
    @ViewBuilder
    private var bottomCardContent: some View {
        switch bottomPageIndex {
        case 0: tripleCardsPage
        case 1: gasCard
        case 2: compassCard
        case 3: batteryInfoCard
        default: tripleCardsPage
        }
    }

    // MARK: - 1. Header (16pt) — 시계와 같은 행

    private var headerSection: some View {
        HStack(spacing: 2) {
            // DIVE MODE label — tappable in debug mode
            HStack(spacing: 2) {
                Image(systemName: "water.waves")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundColor(isDebugMode ? .orange : accent)
                // v2.1 (2026-09-22, 워치 디자인 점검): 상태 배지(DECO/READY)가 붙으면 제목은 자리를 내준다.
                //   시계 왼쪽의 가용 폭은 134pt(205 − 패딩 16 − 시계 여백 55)인데 '≋ DIVE MODE'(≈85) + 심박(≈22) +
                //   DECO 배지(≈40) + 간격은 ≈151pt라, 감압 중에 제목이 'DIVE MO…'로 잘렸다(캡처로 확인).
                //   고정 문구인 제목을 빼고 물결 아이콘·실시간 심박·상태 배지를 남긴다 — 계기 글자는 잘리지 않는다.
                if !classicHeaderShowsStatusBadge {
                    Text(diveModeTitle)
                        .font(.system(size: 12, weight: .heavy, design: .rounded))
                        .foregroundColor(isDebugMode ? .orange : accent)
                        .tracking(0.3)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .onTapGesture {
                if isDebugMode { onDebugTap?() }
            }

            if heartRate > 0 {
                HStack(spacing: 1) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 6))
                        .foregroundColor(DiveColors.figmaRed)
                    Text("\(heartRate)")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundColor(Color(white: 0.55))
                        .monospacedDigit()
                }
                .padding(.leading, 2)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text("a11y.heart_rate".localized))
                .accessibilityValue(Text("\(heartRate)"))
            }

            if decoRequired && isDiving {
                StatusBadge(text: "DECO", color: DiveColors.figmaRed)
            }
            if isReadyMode && !isDiving {
                StatusBadge(text: "READY", color: DiveColors.figmaYellow)
            }

            // 시계 + 워터락 아이콘 영역 확보 (약 55pt)
            Spacer(minLength: 55)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 클래식 헤더에 상태 배지가 그려지는 조건 — 아래 두 `StatusBadge` 분기와 같은 식이어야 한다.
    var classicHeaderShowsStatusBadge: Bool {
        (decoRequired && isDiving) || (isReadyMode && !isDiving)
    }

    // MARK: - 2. Depth (82pt)

    private var depthSection: some View {
        ZStack(alignment: .trailing) {
            VStack(alignment: .leading, spacing: 0) {
                // v2.0.2 (2026-09): 알람 원인 칩 — V5와 **같은 판정**(AlarmCauseChipPolicy)에서 온다.
                //   클래식 상단 배너는 `isDiving && alarmBanner.level >= .warning`이라 SENSOR DELAY(caution)와
                //   센서 상실 hold(isDiving == false)를 구조적으로 못 낸다 — 그 두 상태에서 클래식은 진동만
                //   나고 화면은 한 픽셀도 바뀌지 않았다(워터락 중에는 크라운이 페이지를 넘기지도 않는다).
                //   엔진 알람·배터리는 클래식에 이미 배너가 있어 칩으로 중복시키지 않는다(게이트는
                //   DiveMainView.v5CauseChipInfo 한 곳에만 있다).
                //   칩은 라벨을 **덮는다**(overlay) — 라벨이 계속 이 행의 높이를 정하므로, 칩이 떴다
                //   사라질 때 86pt 수심 숫자의 minimumScaleFactor 결과가 흔들리지 않는다.
                //   이 줄은 y ≈ 34~48로 시스템 시계(x 150~193, y 8~28) 아래이고, 이 VStack의
                //   .padding(.leading, 8) / .padding(.trailing, 72)가 MAX 링 왼쪽(가용 폭 125pt)에 묶는다.
                //   클래식의 DECO 배지는 headerSection에 있어 칩이 떠도 남는다 — V5 히어로와 다른 점이다.
                // 2.2 (fix/classic-truncation): 칩은 **이상적 폭으로 고정**한다(.fixedSize()). 오버레이는 잘리지는 않지만 바탕 뷰의
                //   크기를 **제안받는다** — 칩은 'DEPTH' 라벨 폭(en 45pt, ko·ja·zh 22.5pt)으로 눌려 '↑ AS…', 'SENSOR DE…'로 말줄임됐다
                //   (최종 통합 비평, 레인 캡처). 고정하면 칩은 제 폭(가장 넓은 코드 + 여백 ≈ 107pt)을 쓰고, 그 폭이 이 열(W − 80 = 125pt,
                //   MAX 링 왼쪽)을 넘지 않는다는 것은 ClassicCauseChipFitTests가 워치 UIFont로 14개 언어 × m/ft에서 잰다. Datum 클래식도
                //   같은 방식이다(DatumClassicScreen.depthBand).
                Text("label.depth".localized)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundColor(labelColor)
                    .tracking(1.2)
                    .opacity(alarmCauseCode == nil ? 1 : 0)
                    .accessibilityHidden(alarmCauseCode != nil)
                    .overlay(alignment: .leading) {
                        if let code = alarmCauseCode { v5AlarmCauseChip(code).fixedSize() }
                    }

                HStack(alignment: .lastTextBaseline, spacing: 2) {
                    Text(depthFormatted)
                        .font(.system(size: 86, weight: .bold, design: .rounded))
                        .foregroundColor(classicDepthColor)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        // v1.1.4 (2026-07, 리뷰 P4): 음수 자간 제거(-2.0→-1.0→기본 0) — 핵심 안전 숫자의
                        //   판독성 우선. monospacedDigit 유지, 폭 초과는 minimumScaleFactor(0.5)가 흡수
                        //   (프레임/지오메트리 불변 — 타이포그래피만).
                        .animation(.none, value: depthFormatted)
                    Text(unitSettings.depthUnit.symbol)
                        .font(.system(size: 30, weight: .semibold, design: .rounded))
                        .foregroundColor(labelColor)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text("a11y.current_depth".localized))
                .accessibilityValue(Text("\(depthFormatted) \(unitSettings.depthUnit.symbol)"))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.leading, 8)
            .padding(.trailing, 72)  // MAX 링 영역 확보 — 겹침 방지

            MaxDepthRing(
                label: labelFor(displayConfig.maxRingField),
                value: valueFor(displayConfig.maxRingField),
                progress: displayConfig.maxRingField == .maxDepth ? maxDepth / 40.0 : 0,
                ringColor: displayConfig.maxRingColor
            )
                .frame(width: 68, height: 68)
                .padding(.trailing, 4)
                .accessibilityElement(children: .combine)
                // v1.1.7 (2026-09 감사): 이 링은 사용자가 표시 필드를 바꿀 수 있는데(displayConfig.maxRingField)
                //   a11y 라벨은 '최대 수심'으로, 단위는 수심 단위로 고정돼 있었다. 링을 수온/심박/시간으로
                //   바꾼 VoiceOver 사용자에게는 지표 이름과 단위가 둘 다 틀리게 읽혔다(예: 28도를 "최대 수심 28 m").
                //   → 실제 필드에서 라벨·단위를 가져온다(unitFor가 nil인 필드는 단위 없이 값만).
                .accessibilityLabel(Text(a11yLabelFor(displayConfig.maxRingField)))
                .accessibilityValue(Text(a11yValueFor(displayConfig.maxRingField)))
        }
    }

    // MARK: - 3. ASCENT RATE / NDL (38pt)

    /// v1.1.5 (2026-07): 클래식 상승속도 3단계 색 — V5와 동일 임계(DiveThresholds 9/12).
    ///   rate>12 빨강, >9 주황(경고), 그 외 normal.
    /// v2.0.1 (감사): **상승일 때만** 칠한다. AlarmEngine은 상승에만 알람을 내고 V5는 v1.1.7에서 abs()를
    ///   뗐는데 이 레거시 경로만 남아, 37 m/min 하강이 빨강 — 울리지 않는 알람처럼 보였다(부분 마이그레이션).
    private func classicAscentColor(normal: Color) -> Color {
        // v2.0.2 (2026-09): 판독값이 '--'면 상태색을 칠하지 않는다 — 값이 없는데 칠한 경고색은
        //   울리지 않는 알람으로 읽힌다(아래 v2.0.1 abs() 정정과 같은 이유). V5도 같은 줄을 받는다.
        if ascentReadoutUnavailable { return normal }
        guard ascentRateDisplay < -0.3 else { return normal }   // 상승 = 음수(m/min). V5의 −0.005 m/s와 같은 문턱
        let r = -ascentRateDisplay   // m/min raw (표시 단위 변환 전)
        if r > DiveThresholds.ascentColorCriticalMpm { return DiveColors.figmaRed }
        if r > DiveThresholds.ascentColorWarnMpm { return DiveColors.ndlWarning }
        return normal
    }

    // MARK: - 클래식(레거시) 계기 표시값 — V5와 **같은 술어**를 쓴다
    //
    // v2.0.2 (2026-09): 센서 상실 hold를 접거나 수중 재부팅 복구를 기다리는 동안 V5 경로는 이미
    //   NDL·TTS·상승속도·STOP을 '--'로 그렸는데(v2.0.1), 아이폰 '워치 화면' 설정에서 고를 수 있는
    //   클래식 레이아웃만 멈춘 ∞와 0.0 m/min을 측정값처럼 계속 그렸다 — 2.0.1(148)에 그대로 나갔다.
    //   술어를 새로 만들지 않는다: 화면이 이미 받는 depthDerivedValuesUnavailable 하나를 모든 클래식
    //   판독이 경유한다.
    //   **색과 경고 표식은 일부러 그대로 둔다** — NDL 상태색, label.ndl_critical / label.ndl_warning
    //   배지, 깜빡임은 V5가 가려진 NDL에 경고 삼각형을 유지하는 것과 같은 이유로 남는다(감압 의무는
    //   수심 센서가 죽어도 사실이고, 조직 적산은 계속된다). 경고를 지우는 방향으로는 가지 않는다.
    //   남은 차이 하나: 무효 상태의 수심 숫자는 V5처럼 **점멸하지 않는다**(정적 적색). 클래식 수심 행은
    //   단위 기호와 lastTextBaseline으로 묶여 있어 숫자만 TimelineView로 감싸면 기준선이 사라져 단위가
    //   밀린다 — HStack 전체를 감싸야 하고 그건 울트라 실기 캡처가 선행돼야 한다(오너 판단 대기).

    /// 상승속도 판독값 — 무효면 '--'(V5 v5AscentReferenceValueText와 같은 결과).
    var classicAscentValueText: String {
        if ascentReadoutUnavailable { return "--" }
        return UnitConversion.decimal(abs(ascentInDisplayUnit(ascentRateDisplay)), fractionDigits: 1)
    }

    /// 방향 화살표 — 무효면 그리지 않는다. '--' 옆의 ↓는 측정되지 않은 방향을 진술한다.
    var classicAscentSymbol: String? {
        if ascentReadoutUnavailable { return nil }
        return ascentRateDisplay < 0 ? "arrow.up" : "arrow.down"
    }

    /// NDL 판독값 — 무효면 '--'. 그 상태에서 V5 v5NdlText와 **같은 결과**여야 한다(테스트가 직접 비교한다).
    ///   유효 상태에서는 오늘 식 그대로다(V5의 '~' 범위 밖 접두는 V5 전용 표기라 가져오지 않는다).
    /// 클래식 NDL 값 색 — 종전 DiveColors.ndlColor(shownNdl). 수심 상실 래치면 중립 회색(숨긴 값의 상태색을 칠하지 않는다).
    var classicNdlColor: Color {
        decoReadingsInvalid ? Self.invalidDecoValueColor : DiveColors.ndlColor(for: shownNdl)
    }

    var classicNdlText: String {
        if ndlTtsTextUnavailable { return "--" }
        return shownNdl >= 99 ? "∞" : "\(shownNdl)"
    }

    /// NDL VoiceOver 값 — 무효면 화면과 같은 '--'(새 문자열 없음), 그 외에는 V5와 같은 접근자 그대로.
    ///   이 분기가 빠지면 화면은 '--'인데 음성은 '무제한'을 읽는다.
    var classicNdlA11yValue: Text {
        ndlTtsTextUnavailable ? Text(classicNdlText) : v5NdlA11yValue
    }

    /// 클래식 수심 숫자 색 — 무효면 V5와 **같은 입력**(alarmLevelRaw)에서 나온 색을 쓴다.
    ///   호출부가 hold에는 2를, 복구 대기에는 0을 넘기므로 hold=적색·대기=흰색으로 V5와 정확히 같아진다.
    ///   평상시에는 사용자 설정 색 그대로다(알람 중 클래식 수심 색 문제는 별건 — 오너 판단 대기). 이 속성은 플래그를 끈 종전 클래식
    ///   전용이다 — Datum 클래식(DatumClassicGate.isOn)은 2.2 최종 통합에서 수심 숫자가 경보 수준에 반응한다(datumClassicBody 참고).
    var classicDepthColor: Color {
        (depthDerivedValuesUnavailable || depthSignalRaw > 0) ? v5DepthAlarmColor : displayConfig.depthColor
    }

    private var ascentRateCard: some View {
        // v2.1 (2026-09-22, 전체 점검): 두 행(라벨 줄 + 값 줄)만 쌓는다 — 행 간격 0, 세로 여백 1.5. 콘텐츠 34.6pt가
        //   legacyBody의 39pt 프레임 안(36pt)에 **배율 1**로 들어간다(Audit21W2 테스트가 UIFont 줄 높이로 잰다).
        //   종전에는 36pt 프레임 − 여백 10 = 26pt에 45pt를 넣어 NDL이 0.6 바닥(~12pt)으로 눌렸고, NDL ≤ 5분·감압 중에는
        //   세 번째 경고 줄이 카드 테두리를 넘었다.
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if let sym = classicAscentSymbol {
                    Image(systemName: sym)
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundColor(classicAscentColor(normal: labelColor))
                        .frame(width: 14)
                } else {
                    // 무효 상태에서도 라벨 시작 x는 그대로 — 14pt 자리를 비워 둔다(폭 예산 불변).
                    Color.clear.frame(width: 14, height: 1)
                }
                Text("label.ascent_rate".localized)
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundColor(labelColor)
                    .tracking(0.5)
                Spacer(minLength: 4)
                Text("label.ndl".localized)
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundColor(labelColor)
                    .tracking(0.5)
            }

            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(classicAscentValueText)
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundColor(classicAscentColor(normal: .white))  // 임계는 m/min raw (DiveThresholds 9/12)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)  // v4.0.8 (audit fix M10): Dynamic Type 안전
                    .animation(.none, value: ascentRateDisplay)
                Text(" \(unitSettings.depthUnit.symbol)/min")
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundColor(dimColor)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text("a11y.ascent_rate".localized))
                    .accessibilityValue(Text("\(classicAscentValueText) \(unitSettings.depthUnit.symbol)/min"))

                Spacer(minLength: 4)

                // v2.1 (2026-09-22, 전체 점검): NDL 값 + (단위 또는 경고 단어)를 한 VoiceOver 요소로 묶는다. 종전에는 요소가
                //   단위 Text(" min")에 붙어 있어, 그 자리를 경고 단어가 쓰면 NDL 낭독이 사라진다.
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    // v2.0.2: 표시 문자열만 접근자로 — 색·깜빡임·아래 경고 배지는 V5와 같게 멈춘 값을 계속
                    //   읽는다(감압 의무는 센서가 죽어도 사실이다. 경고 억제 금지).
                    Text(classicNdlText)
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundColor(classicNdlColor)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)  // v4.0.8 (audit fix M10): Dynamic Type 안전
                        .opacity(ndlBlinking && !decoReadingsInvalid ? 0.6 : 1.0)  // v4.0.8 (audit fix U3): 0.2 → 0.6
                        .animation(.none, value: shownNdl)
                    // v4.0.8 (audit fix M9): 색맹 사용자도 인지 가능하도록 NDL 위험 시 텍스트 라벨 추가
                    // v2.1 (2026-09-22, 전체 점검): 경고 단어는 **값 바로 옆(단위 자리)**에 — 세 번째 줄이 아니다.
                    //   세 번째 줄은 카드에 들어갈 높이가 없어(최소 38.5pt / 가용 26pt) 테두리 밖으로 넘쳤고, 그 순간이
                    //   정확히 NDL 임박·감압 의무 전 구간이었다. 라벨 줄(상승 속도 라벨 옆)은 pl 'NIEBEZPIECZEŃSTWO'가
                    //   165pt 폭을 넘어 들어가지 않는다. 단위 'min'은 이 상태에서만 경고 단어에 자리를 내준다(위 라벨 줄의
                    //   'NDL'과 위치가 이 값의 정체를 계속 말한다). 폭은 Audit21W2 테스트가 14개 로케일로 잰다.
                    if shownNdl <= 5 && shownNdl < 99 && !decoReadingsInvalid {
                        Text(shownNdl <= 1 ? "label.ndl_critical".localized : "label.ndl_warning".localized)
                            .font(.system(size: 8, weight: .heavy, design: .rounded))
                            .foregroundColor(DiveColors.ndlColor(for: shownNdl))
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.leading, 3)
                    } else {
                        Text(" min")
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .foregroundColor(dimColor)
                    }
                }
                // 경고 단어는 낭독하지 않는다 — 값이 이미 분 수를 말한다(종전 accessibilityHidden과 같은 결정).
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("a11y.ndl".localized))
                .accessibilityValue(classicNdlA11yValue)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 1.5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: cardRadius, style: .continuous).fill(cardBg))
        .overlay(RoundedRectangle(cornerRadius: cardRadius, style: .continuous).stroke(cardBorderColor, lineWidth: 1))
    }

    // MARK: - Page 0: TIME / AVG / TEMP

    private var tripleCardsPage: some View {
        let fields = displayConfig.bottomCardFields
        return HStack(spacing: 4) {
            ForEach(0..<min(fields.count, 3), id: \.self) { i in
                let field = fields[i]
                CompactMetricCard(
                    label: labelFor(field),
                    value: valueFor(field),
                    unit: unitFor(field),
                    valueColor: colorFor(field)
                )
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text(a11yLabelFor(field)))
                .accessibilityValue(Text("\(valueFor(field))\(unitFor(field).map { " \($0)" } ?? "")"))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Accessibility label for a field (distinct from the short visual label).
    private func a11yLabelFor(_ field: DiveDataField) -> String {
        switch field {
        case .diveTime:   return "a11y.dive_time".localized
        case .avgDepth:   return "display.field.avg_depth".localized
        case .waterTemp:  return "a11y.water_temp".localized
        case .maxDepth:   return "a11y.max_depth".localized
        case .heartRate:  return "a11y.heart_rate".localized
        default:          return field.rawValue
        }
    }

    // MARK: - Field Rendering Helpers

    private func labelFor(_ field: DiveDataField) -> String {
        switch field {
        case .diveTime:   return "TIME"
        case .avgDepth:   return "AVG"
        case .waterTemp:  return "TEMP"
        case .maxDepth:   return "MAX"
        case .heartRate:  return "HR"
        case .tissueLoad: return "TISSUE"
        case .safetyStop: return "SAFETY"
        case .gf:         return "GF"
        default:          return field.rawValue.uppercased()
        }
    }

    private func valueFor(_ field: DiveDataField) -> String {
        switch field {
        case .diveTime:   return diveTime
        case .avgDepth:   return v5DepthStr(avgDepth)
        case .waterTemp:  return v5TempText
        case .maxDepth:   return v5DepthStr(maxDepth)
        case .heartRate:  return Self.classicHeartRateText(heartRate)
        case .tissueLoad: return "--"
        case .safetyStop: return "--"
        case .gf:         return "\(Int(gfLow * 100))/\(Int(gfHigh * 100))"
        default:          return "--"
        }
    }

    /// v2.1 (2026-09-22, 전체 점검): 클래식 슬롯·링의 심박 — 측정값이 없으면(0) '--'.
    ///   호출부가 넘기는 liveHeartRate는 30초간 실제 샘플이 없으면 0이 된다('0 = 없음' — DiveMainView). 헤더는 이미
    ///   `heartRate > 0`일 때만 그리는데 슬롯과 MAX 링은 빨간 '0 bpm'을 측정값처럼 찍었다(젖은·차가운 손목에서 흔하다).
    ///   VoiceOver 값도 이 문자열에서 합성된다(a11yValueFor / tripleCardsPage).
    static func classicHeartRateText(_ bpm: Int) -> String {
        bpm > 0 ? "\(bpm)" : "--"
    }

    /// VoiceOver용 값 — 해당 필드의 실제 단위를 붙인다(단위가 없는 필드는 값만).
    private func a11yValueFor(_ field: DiveDataField) -> String {
        let value = valueFor(field)
        if let unit = unitFor(field) { return "\(value) \(unit)" }
        return value
    }

    private func unitFor(_ field: DiveDataField) -> String? {
        switch field {
        case .avgDepth, .maxDepth: return unitSettings.depthUnit.symbol
        case .waterTemp:           return unitSettings.temperatureUnit.symbol
        case .heartRate:           return "bpm"
        default:                   return nil
        }
    }

    private func colorFor(_ field: DiveDataField) -> Color {
        switch field {
        // 의미적 고정 색상 — 사용자 액센트로 덮어쓰지 않음
        case .heartRate:  return DiveColors.figmaRed       // 빨강 = 심박
        case .maxDepth:   return DiveColors.figmaOrange    // 주황 = 수심 경고
        // 그 외 일반 필드(diveTime, avgDepth, waterTemp, ndl, ascentRate, tissueLoad, gf, …)는 액센트 따라감
        default:          return accent
        }
    }

    // MARK: - Page 1: Gas Card

    private var gasCard: some View {
        let isNitrox = tankConfig.tankType == .nitrox

        return VStack(spacing: 3) {
            HStack {
                Text("label.breathing_gas".localized)
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundColor(labelColor)
                    .tracking(0.5)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(isNitrox ? "NITROX" : "AIR")
                    .font(.system(size: 8, weight: .bold, design: .rounded))
                    .foregroundColor(DiveColors.figmaGreen)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(DiveColors.figmaGreen.opacity(0.15)))
            }

            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(tankConfig.oxygenPercent)%")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .monospacedDigit()
                        .lineLimit(1)
                    Text("O₂ / N₂ \(100 - tankConfig.oxygenPercent)%")
                        .font(.system(size: 8, weight: .medium, design: .rounded))
                        .foregroundColor(dimColor)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                // v2.1 (2026-09-22, 전체 점검): 이 숫자는 **다이브 전 설정한 시작 압력**이고 다이브 내내 변하지 않는다.
                //   종전에는 '압력'(gas.pressure) 라벨 아래 '안전' 초록으로 그려, 25 m에서 40분이 지나도 '압력 200 bar'가
                //   실시간 잔압처럼 읽혔다. 이 앱에는 트랜스미터가 없다(CLAUDE.md — 가스 화면의 압력은 추정치이거나 설정값이다).
                //   V5 페이지 4의 START 칸과 같은 처리: 시작값이라고 라벨을 달고(label.tank_start) 상태색이 아닌 중립 회색.
                //   카드 높이(70pt)는 이미 콘텐츠로 꽉 차 추정치 + SPG 확인 문구 줄을 넣을 자리가 없다 — 추정은 V5 페이지 4가 맡는다.
                VStack(alignment: .trailing, spacing: 1) {
                    Text("label.tank_start".localized)
                        .font(.system(size: 8, weight: .medium, design: .rounded))
                        .foregroundColor(labelColor)
                        .lineLimit(1)
                        .fixedSize()
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(Int(tankConfig.startBar.rounded()))")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundColor(dimColor)   // v2.1: 설정 상수 — 의미색(초록) 금지
                            .monospacedDigit()
                            .lineLimit(1)
                        Text("bar")
                            .font(.system(size: 8, weight: .medium, design: .rounded))
                            .foregroundColor(dimColor)
                    }
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: cardRadius, style: .continuous).fill(cardBg))
        .overlay(RoundedRectangle(cornerRadius: cardRadius, style: .continuous).stroke(cardBorderColor, lineWidth: 1))
    }

    // MARK: - Page 2: Compass

    private var compassCard: some View {
        // v1.1.7 (2026-09): 30fps 관찰은 이 카드 안에서만 일어난다 — 화면 전체가 아니라.
        V5CompassCardContent(
            compassManager: compassManager,
            fallbackHeading: heading,
            labelColor: labelColor,
            dimColor: dimColor
        )
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: cardRadius, style: .continuous).fill(cardBg))
        .overlay(RoundedRectangle(cornerRadius: cardRadius, style: .continuous).stroke(cardBorderColor, lineWidth: 1))
    }

    // MARK: - Page 3: System Info

    private var batteryInfoCard: some View {
        let batteryPct = Int((max(0, min(batteryLevel, 1.0)) * 100).rounded())
        let gasName = tankConfig.tankType == .air ? "AIR" : "EAN\(tankConfig.oxygenPercent)"

        return VStack(spacing: 4) {
            HStack {
                Text("SYSTEM INFO")
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundColor(labelColor)
                    .tracking(0.5)
                    .lineLimit(1)
                Spacer(minLength: 4)
                HStack(spacing: 2) {
                    Image(systemName: batteryIconName)
                        .font(.system(size: 10))
                        .foregroundColor(batteryColor)
                    Text("\(batteryPct)%")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundColor(batteryColor)
                        .monospacedDigit()
                }
            }

            HStack(spacing: 4) {
                SysInfoCell(label: "BATTERY", value: "\(batteryPct)%", color: batteryColor)
                SysInfoCell(label: "GAS", value: gasName, color: .white)
                SysInfoCell(label: "GF", value: "\(Int(gfLow * 100))/\(Int(gfHigh * 100))", color: accent)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: cardRadius, style: .continuous).fill(cardBg))
        .overlay(RoundedRectangle(cornerRadius: cardRadius, style: .continuous).stroke(cardBorderColor, lineWidth: 1))
    }

}

// MARK: - Helper Views (v4.0.7 — 정의 누락 빌드 차단 해결)
// 이전 빌드는 DerivedData 캐시 .o로 가짜 성공 → 5월 11일 ScubaMainScreenV2 수정 후 정의 미보충 발견.

/// 나침반 카드 내용 — **여기서만** CompassManager를 관찰한다.
///
/// v1.1.7 (2026-09, 감사): ScubaMainScreenV2가 관찰자였을 때는 다이빙 중 30fps 보간 갱신이
/// 매번 화면 전체(8,000줄 body)를 무효화했다. 관찰을 heading을 실제로 그리는 이 카드로 좁히면
/// 나침반 페이지를 보고 있을 때만 30fps 재렌더가 일어난다. (CompassView.swift:280과 같은 패턴.)
struct V5CompassCardContent: View {   // fileprivate 불가 — 스와이프 카드 확장(다른 파일)이 cardinal(_:)을 쓴다
    @ObservedObject var compassManager: CompassManager
    /// 나침반 하드웨어를 못 쓸 때 상위가 주입하는 heading.
    let fallbackHeading: Double
    let labelColor: Color
    let dimColor: Color

    private var liveHeading: Double {
        compassManager.isAvailable ? compassManager.heading : fallbackHeading
    }
    private var normalizedHeading: Int {
        Int((liveHeading.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360))
    }
    /// 지금 이 방위를 믿어도 되는가 — V5 나침반 페이지(V5CompassDepthPage)와 **같은 술어**.
    ///
    /// v2.0.1 (감사 3라운드 F074/F107/F118): v2.0 감사가 유효성 게이트를 V5 페이지에만 넣고 이 레거시(CLASSIC)
    ///   카드에는 이식하지 않았다. 그래서 CLASSIC 레이아웃을 고른 다이버에게는 CoreLocation이
    ///   headingAccuracy < 0(자기 간섭·보정 필요)으로 무효라고 표시한 방위가 흰 3자리 정밀 방위 + 시안 방위 문자 +
    ///   살아 있는 테이프로 그대로 그려졌다. V5 페이지와 같은 처리로 맞춘다: 숫자는 `--`(뒤의 `°`와 합쳐 `--°`)를
    ///   흐린 색으로, 방위 문자는 비우고, 테이프는 기하는 그대로 둔 채 0.28로 흐린다(V5CompassDepthDial과 같은 계수 —
    ///   판독부만 지우면 테이프가 같은 거짓말을 한다), VoiceOver도 `compass.unavailable`로 갈린다.
    ///   fallbackHeading(하드웨어 미가용)도 이 술어가 isAvailable을 요구하므로 함께 걸러진다.
    private var headingIsValid: Bool { compassManager.isAvailable && compassManager.isHeadingValid }

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text("label.compass".localized)
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundColor(labelColor)
                    .tracking(0.5)
                    .lineLimit(1)
                Spacer(minLength: 4)
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(V5CompassCardContent.readoutDigits(normalizedHeading, isValid: headingIsValid))
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundColor(headingIsValid ? .white : dimColor)
                        .monospacedDigit()
                        .lineLimit(1)
                    Text("°")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundColor(dimColor)
                }
                Text(V5CompassCardContent.readoutCardinal(liveHeading, isValid: headingIsValid))
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    // 2.2 (추가 결정 5 리뷰): 클래식 액센트는 DatumClassicGate가 정한다 — figmaCyan은 워치 Datum 전체 플래그를 따라,
                    //   플래그가 나뉘면 롤백 클래식에 보드 블루가 남았다. 이 카드는 롤백 클래식(legacyBody 3페이지)에서만 그려진다.
                    .foregroundColor(DatumClassicGate.accent)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("label.compass".localized))
            .accessibilityValue(headingIsValid
                                ? Text("\(normalizedHeading)°, \(V5CompassCardContent.cardinal(liveHeading))")
                                : Text("compass.unavailable".localized))

            CompassTapeBar(heading: liveHeading)
                .opacity(V5CompassCardContent.tapeOpacity(isValid: headingIsValid))
                .accessibilityHidden(true)   // 값은 위 판독부가 말한다
                .frame(maxHeight: .infinity)
        }
    }

    /// v2.0.1 (감사 3라운드 F074/F107/F118): 판독부 숫자 — 무효면 숫자를 짓지 않는다. 순수 함수(테스트 고정).
    nonisolated static func readoutDigits(_ normalizedHeading: Int, isValid: Bool) -> String {
        isValid ? String(format: "%03d", normalizedHeading) : "--"
    }

    /// v2.0.1 (감사 3라운드 F074/F107/F118): 방위 문자 — 무효면 비운다(시안색 "N"이 방향을 주장하지 않게).
    nonisolated static func readoutCardinal(_ heading: Double, isValid: Bool) -> String {
        isValid ? cardinal(heading) : ""
    }

    /// v2.0.1 (감사 3라운드 F074/F107/F118): 테이프 불투명도 — V5CompassDepthDial의 `isValid ? 1.0 : 0.28`과 같은 계수.
    nonisolated static func tapeOpacity(isValid: Bool) -> Double {
        isValid ? 1.0 : 0.28
    }

    // v2.0.1: nonisolated — 순수 함수라 격리가 필요 없고, 위 순수 판독 함수와 테스트가 동기 호출한다.
    nonisolated static func cardinal(_ deg: Double) -> String {
        let d = (deg.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        let names = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        return names[Int((d + 22.5) / 45.0) % 8]
    }
}

struct V5ReferenceDepthGauge: View {   // v2.1: private → internal — 순수 판정(railOpacity/drawsLevel)을 테스트가 부른다
    let currentDepth: Double
    let maxScale: Double
    let accentColor: Color
    var isFeet: Bool = false
    /// v1.1.7 (레퍼런스 정합): 현재 수심 위치의 밝은 캡(시안의 밝은 파랑 띠). .clear면 미표시.
    var highlightColor: Color = .clear
    /// v2.1 (2026-09-22, 전체 점검): 지금 수심 판독이 유효한가. 거짓이면(센서 상실 hold를 접었을 때·수중 재부팅 복구 대기)
    ///   채움과 캡을 그리지 않고 눈금·라벨은 기하 그대로 0.28로 흐린다 — V5CompassDepthDial의 무효 방위와 같은 계수.
    ///   종전에는 호출부가 넘기는 0 m 때문에 채움이 없는 **수면 그림과 픽셀 단위로 같았다.**
    var isValid: Bool = true

    /// 레일 전체 불투명도(순수) — 무효면 0.28(V5CompassDepthDial·V5CompassCardContent.tapeOpacity와 같은 계수).
    static func railOpacity(isValid: Bool) -> Double { isValid ? 1.0 : 0.28 }

    /// 수위 채움·캡을 그리는가(순수) — 유효하고 채움이 반 픽셀보다 클 때만.
    static func drawsLevel(isValid: Bool, fillHeight: CGFloat) -> Bool { isValid && fillHeight > 0.5 }

    /// v1.1.7: maxScale이 40을 넘으면 라벨도 함께 늘어난다(10 m 간격).
    private var majorMarks: [Int] { stride(from: 0, through: Int(maxScale.rounded()), by: 10).map { $0 } }

    var body: some View {
        GeometryReader { geo in
            let height = geo.size.height
            // v1.1.7 (2026-09, 오너 요청): **0이 아래, 40이 위**로 뒤집었다.
            //   시안은 0을 위에 두지만, 오너 판단대로 아래에서 차오르는 쪽이 게이지로 훨씬 잘 읽힌다 —
            //   막대 길이가 곧 수심이 되기 때문이다. 시안과의 의도적 편차이고, 되돌리려면 yPosition의
            //   1 - (mark/maxScale)에서 1 -만 빼면 된다.
            //
            //   채움 방식도 함께 바꿨다. 종전은 '현재 수심에서 아래로 9m 띠'였는데, 축을 뒤집으면 그 띠가
            //   현재 수심보다 **위쪽**(= 더 깊은 쪽)에 뜨는 셈이라 읽히지 않는다. 이제 0(맨 아래)부터
            //   현재 수심까지 채우는 수위 방식이고, 채움 끝(현재 수심)에 밝은 캡이 '지금 여기'를 찍는다.
            let clampedDepth = min(max(currentDepth, 0), maxScale)
            let fillTopY = yPosition(for: clampedDepth, height: height)   // 현재 수심 = 채움의 윗 끝
            let fillHeight = max(0, height - fillTopY)                    // 0(맨 아래)까지
            let capHeight: CGFloat = 7

            ZStack(alignment: .topLeading) {
                // 트랙 (배경)
                Rectangle()
                    .fill(DiveColors.v5ReferenceRule)   // v1.1.7: 값은 같았지만 리터럴이었다 — 토큰으로
                    .frame(width: 0.8, height: height)
                    .position(x: 25.5, y: height / 2)   // v1.1.7: 채움과 같은 축(종전 29는 3.5pt 어긋남)

                // 수위 채움 — Phase 1 (Pressure Slate): 라이브 수치 암시적 애니메이션 금지(E-4).
                // v2.1: 무효 판독이면 채움·캡 없음(Self.drawsLevel).
                if Self.drawsLevel(isValid: isValid, fillHeight: fillHeight) {
                    Rectangle()
                        .fill(accentColor)
                        .frame(width: 15, height: fillHeight)
                        .position(x: 25.5, y: fillTopY + fillHeight / 2)
                    // 현재 수심 위치 밝은 캡
                    Rectangle()
                        .fill(highlightColor)
                        .frame(width: 15, height: min(capHeight, fillHeight))
                        .position(x: 25.5, y: fillTopY + min(capHeight, fillHeight) / 2)
                }

                // Ticks (2m 간격)
                ForEach(0...Int(maxScale.rounded()), id: \.self) { rawMark in
                    if rawMark % 2 == 0 {
                        let isMajor = rawMark % 10 == 0
                        let y = yPosition(for: Double(rawMark), height: height)
                        Rectangle()
                            .fill(tickColor(for: Double(rawMark), currentDepth: clampedDepth))
                            .frame(width: isMajor ? 8 : 5, height: 0.7)
                            .position(x: isMajor ? 24 : 25.5, y: y)
                    }
                }

                // Major labels (0, 10, 20, 30, 40)
                ForEach(majorMarks, id: \.self) { mark in
                    // 눈금 위치는 m 기반(수심 fill과 일치), 라벨만 사용자 단위로 변환(피트면 ft값).
                    let markLabel = isFeet ? Int((Double(mark) * 3.28084).rounded()) : mark
                    // v1.1.7 (2026-09, 감사): 피트에서 최상단 라벨이 "131"(= 40 m, 센서 한계이자
                    //   DEPTH_LIMIT 경보 발화 수심)인데 SF Mono 9pt로 16.7pt라 16pt 프레임을 넘어
                    //   "13"/"1"로 줄바꿈됐다. 프레임을 18로 넓히고(게이지는 x 18~24에 아무것도 그리지
                    //   않는다) 한 줄 + 축소를 건다.
                    Text("\(markLabel)")
                        .font(.system(size: 9, weight: .regular, design: .monospaced))
                        .foregroundColor(.white.opacity(0.88))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(width: 18, alignment: .trailing)
                        .position(
                            x: 9,
                            y: min(max(yPosition(for: Double(mark), height: height), 4), height - 4)
                        )
                }
            }
            // v2.1: 무효 판독이면 레일 전체를 흐린다 — 눈금은 남아 축척(최대 수심 기반)을 계속 말하되 '수면'으로 읽히지 않는다.
            .opacity(Self.railOpacity(isValid: isValid))
        }
    }

    /// y 좌표 — **0이 아래(height), maxScale이 위(0)**. 오너 요청으로 시안과 반대 방향이다.
    private func yPosition(for mark: Double, height: CGFloat) -> CGFloat {
        height * CGFloat(1.0 - mark / maxScale)
    }

    private func tickColor(for mark: Double, currentDepth: Double) -> Color {
        // 채움(0~현재 수심) 위의 눈금은 어둡게, 그 위(아직 도달하지 않은 구간)는 밝게.
        mark <= currentDepth ? Color.black.opacity(0.48) : Color.white.opacity(0.42)
    }
}

/// 상태 표시 배지 (DECO, READY 등)
struct StatusBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 9, weight: .heavy, design: .rounded))
            .foregroundColor(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule().fill(color)
            )
    }
}

/// 최대 수심 링 디스플레이 (우상단)
struct MaxDepthRing: View {
    let label: String
    let value: String        // v4.0.7: valueFor가 String 반환하므로 String으로 받음
    let progress: Double     // 0.0~1.0
    let ringColor: Color

    var body: some View {
        ZStack {
            Circle()
                .stroke(ringColor.opacity(0.15), lineWidth: 4)
            Circle()
                .trim(from: 0, to: max(0, min(1, progress)))
                .stroke(ringColor, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                // Phase 1 (Pressure Slate): 라이브 수치 암시적 애니메이션 금지(E-4) — easeOut 제거.
            VStack(spacing: 0) {
                Text(label)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(Color(white: 0.6))
                    .tracking(0.5)
                // v2.1 (2026-09-22, 전체 점검): lineLimit(1). 줄 제한이 없으면 SwiftUI는 축소보다 줄바꿈을 먼저 하고,
                //   68pt 링 높이에는 두 줄이 들어간다 — 링을 다이브 시간으로 둔 채 1시간을 넘기면 '1:05:23'(≈74~81pt)이
                //   '1:05:2' / '3'으로 갈라졌다. 한 줄이면 0.6 바닥(13.2pt)에서 ≈49pt로 링 안에 들어간다.
                Text(value)
                    .font(.system(size: 22, weight: .heavy, design: .rounded))
                    .foregroundColor(.white)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
    }
}

/// 하단 3분할 메트릭 카드 (TIME / AVG / TEMP)
struct CompactMetricCard: View {
    let label: String
    let value: String
    let unit: String?
    let valueColor: Color

    var body: some View {
        VStack(spacing: 1) {
            Text(label)
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(Color(white: 0.6))
                .tracking(0.5)
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(value)
                    .font(.system(size: 16, weight: .heavy, design: .rounded))
                    .foregroundColor(valueColor)
                    .monospacedDigit()
                    .lineLimit(1)   // v2.1 (2026-09-22, 전체 점검): MaxDepthRing과 같은 이유 — 줄바꿈보다 축소가 먼저다
                    .minimumScaleFactor(0.7)
                if let unit = unit {
                    Text(unit)
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(Color(white: 0.6))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.sRGB, red: 0.08, green: 0.08, blue: 0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color(white: 0.15), lineWidth: 1)
        )
    }
}

/// 컴퍼스 테이프 바 (헤딩 시각화)
/// 중앙에 현재 방향, 좌우로 ±각도 표시
struct CompassTapeBar: View {
    let heading: Double

    /// 30도 간격 라벨 (N/E/S/W는 카디널, 그 외는 도수)
    private func tapeLabel(_ deg: Int) -> String? {
        switch deg {
        case 0:   return "N"
        case 30:  return "30"
        case 60:  return "60"
        case 90:  return "E"
        case 120: return "120"
        case 150: return "150"
        case 180: return "S"
        case 210: return "210"
        case 240: return "240"
        case 270: return "W"
        case 300: return "300"
        case 330: return "330"
        default:  return nil
        }
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let centerY = geo.size.height / 2
            let degreesPerPixel: Double = 0.5
            let visibleRange: Double = width * degreesPerPixel
            let halfRange = visibleRange / 2
            let normalizedHeading = (heading.truncatingRemainder(dividingBy: 360) + 360)
                                    .truncatingRemainder(dividingBy: 360)

            ZStack {
                // 눈금 — 5° 단위로 촘촘하게
                ForEach(Array(stride(from: -180.0, through: 180.0, by: 5.0)), id: \.self) { tick in
                    let absoluteTick = (tick + normalizedHeading + 360)
                                        .truncatingRemainder(dividingBy: 360)
                    let offsetFromCenter = tick
                    if abs(offsetFromCenter) < halfRange + 10 {
                        let x = width / 2 + CGFloat(offsetFromCenter / degreesPerPixel)
                        let isMajor = absoluteTick.truncatingRemainder(dividingBy: 30) < 2.5
                        let isMid = absoluteTick.truncatingRemainder(dividingBy: 10) < 2.5
                        // 카디널(0/90/180/270)은 더 굵게
                        let isCardinal = absoluteTick.truncatingRemainder(dividingBy: 90) < 2.5

                        if isCardinal {
                            Rectangle()
                                .fill(Color.white)
                                .frame(width: 2, height: 14)
                                .position(x: x, y: centerY + 1)
                        } else if isMajor {
                            Rectangle()
                                .fill(Color.white.opacity(0.85))
                                .frame(width: 1.5, height: 11)
                                .position(x: x, y: centerY + 1)
                        } else if isMid {
                            Rectangle()
                                .fill(Color.white.opacity(0.45))
                                .frame(width: 1, height: 7)
                                .position(x: x, y: centerY + 2)
                        } else {
                            // 5° tick — 가장 짧음
                            Rectangle()
                                .fill(Color.white.opacity(0.22))
                                .frame(width: 0.7, height: 4)
                                .position(x: x, y: centerY + 4)
                        }
                    }
                }

                // 30° 간격 라벨 (N/E/S/W + 도수)
                ForEach(-2...2, id: \.self) { idx in
                    let baseDeg = (Int(normalizedHeading) / 30) * 30 + idx * 30
                    let normalDeg = ((baseDeg % 360) + 360) % 360
                    let offsetDeg = Double(baseDeg) - normalizedHeading
                    let x = width / 2 + offsetDeg / degreesPerPixel

                    if let label = tapeLabel(normalDeg), abs(offsetDeg) < halfRange + 10 {
                        let isCardinal = ["N", "E", "S", "W"].contains(label)
                        let isNorth = label == "N"
                        // v4.0.9: N 색상이 경고색(노랑/빨강)과 혼동되는 문제 해결.
                        // 색상은 카디널 공통(시안)으로 통일하고, N은 폰트 크기/그림자 강도로만 강조.
                        // 2.2 (추가 결정 5 리뷰): 카디널 색·북쪽 빛·중앙 표지는 클래식 액센트(DatumClassicGate.accent) — V5CompassCardContent와 같다.
                        Text(label)
                            .font(.system(
                                size: isNorth ? 13 : (isCardinal ? 11 : 8),
                                weight: isCardinal ? .heavy : .bold,
                                design: .rounded
                            ))
                            .foregroundColor(
                                isCardinal ? DatumClassicGate.accent :
                                Color.white.opacity(0.7)
                            )
                            .shadow(color: isNorth ? DatumClassicGate.accent.opacity(0.7) : .clear, radius: 3)
                            .position(x: x, y: centerY - 8)
                    }
                }

                // 중앙 표시 (▼) — 상단
                Path { path in
                    path.move(to: CGPoint(x: 4, y: 6))
                    path.addLine(to: CGPoint(x: 0, y: 0))
                    path.addLine(to: CGPoint(x: 8, y: 0))
                    path.closeSubpath()
                }
                .fill(DatumClassicGate.accent)
                .frame(width: 8, height: 6)
                .position(x: width / 2, y: centerY + 12)
            }
        }
        .frame(height: 36)
    }
}

/// SysInfoCell — 시스템 정보 칸 (BATTERY/GAS/GF)
struct SysInfoCell: View {
    let label: String
    let value: String
    let color: Color

    var body: some View {
        VStack(spacing: 1) {
            // v2.1 (2026-09-22, 전체 점검): 라벨 7 → 9pt. 7pt(캡 높이 ~0.75 mm)는 마스크 너머로 읽히지 않는다 —
            //   이 앱의 워치 글자 하한은 8pt다(CLAUDE.md). 9pt는 다른 클래식 카드 라벨과 같은 크기이고,
            //   셀(30pt, 여백 4)과 카드(70pt) 높이 안에 들어간다. 값의 축소 바닥도 0.6(6.6pt) → 0.75(8.25pt).
            Text(label)
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(Color(white: 0.6))
                .tracking(0.4)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 11, weight: .heavy, design: .rounded))
                .foregroundColor(color)
                .monospacedDigit()
                .minimumScaleFactor(0.75)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(white: 0.05))
        )
    }
}

// v4.0.7: Triangle은 DiveMainView.swift에서 이미 정의됨 — 중복 정의 제거
