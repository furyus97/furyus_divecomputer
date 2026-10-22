//
//  FreediveReferencePager.swift
//  watch Watch App
//
//  v1.1.7 (2026-09) 시안(FREEDIVING COMPUTER)의 프리다이브 계기 화면 — 종목별 3페이지 크라운 회전.
//
//  시안 MODE OVERVIEW가 세 종목 × 세 화면을 정의한다. 종목은 색으로 구분된다:
//    DEPTH  = 시안   0 레일+판독부  1 원형 다이얼  2 수심 프로파일
//    DYNAMIC= 라임   0 거리바+판독부 1 페이스 차트  2 요약
//    STATIC = 앰버   0 홀드 링       1 심박 추이    2 세션
//
//  여기서는 엔진(FreediveStateEngine)의 공개 상태만 읽어 파생값을 만든다 — 엔진은 건드리지 않는다.
//
//  세션 제어(타이머 토글/랩 입력/세션 종료)는 시안에 없다. 그런데 STA/DYN은 타이머를 사람이
//  눌러 시작·정지하는 종목이라 제어가 없으면 세션 자체가 성립하지 않는다. 그래서 제어 화면
//  (FreediveMainScreen)을 **크라운 페이지 하나로** 편입한다 — 스쿠버 시안에서 가스/탱크 페이지를
//  같은 언어로 되살린 것과 같은 처리다. 페이지 순서는 종목이 결정한다:
//    · 수심 종목(CWT/CWTB/FIM): 잠수 감지가 자동이므로 계기 0·1·2 다음에 제어(3).
//    · STA/DYN/DNF: 첫 동작이 '타이머 시작'이므로 제어(0)를 먼저 두고 계기 1·2·3.
//  기본 페이지도 그 규칙을 따른다 — 세션에 들어오자마자 필요한 것이 화면에 있어야 한다.
//

import SwiftUI

#if os(watchOS)

struct FreediveReferencePager<Controls: View>: View {
    @ObservedObject var engine: FreediveStateEngine
    let discipline: FreediveDiscipline
    let depthUnit: DepthUnit
    let temperatureUnit: TemperatureUnit
    /// 실시간 심박(없으면 nil).
    var heartRate: Int? = nil
    /// 수온 — 섭씨 원값(표시 단위 변환은 이 뷰가 한다).
    var waterTemperature: Int? = nil
    /// DYN 풀 길이(m) — 거리·페이스 계산에 쓴다.
    var poolLength: Double = 25
    /// v1.1.7: 야드 풀이면 거리·페이스를 야드로 표시한다(저장은 항상 m).
    var poolIsYards: Bool = false
    /// v1.1.7: 사용자 설정의 실제 목표값. 게이지·링의 상한은 여기서만 온다 —
    ///   화면이 목표를 지어내면 다이버가 자기 계획이 아닌 눈금을 보고 판단한다.
    var staTargetSeconds: Int = 180
    /// DYN 목표 거리 — 이미 표시 단위(풀 단위)다. 다시 환산하지 않는다.
    var dynTargetDisplay: Double = 75
    /// v1.1.7 (2026-09, 2차 감사): 시스템 워터락 상태. 계기 페이지 0·1·2는 이 값을 받지 않아
    ///   잠긴 화면과 안 잠긴 화면이 완전히 똑같았다 — 탭이 왜 안 먹는지 화면만 봐서는 알 수 없다.
    var isWaterLockActive: Bool = false
    /// 수심 신호 신선도. false면 화면의 수심은 마지막 관측값이고 갱신되지 않는다 —
    /// 큰 숫자를 그대로 흰색으로 두면 다이버가 살아 있는 값으로 읽는다.
    var isDepthSignalAvailable: Bool = true
    // 수심 신호가 늦다 — 마지막 수락 측정이 5 s보다 오래됐다(FreediveDisplayRules.DepthSignal.delayed). 숫자는 그대로 두고
    // 주의색으로 그린다. 끊김(isDepthSignalAvailable == false)이 이것보다 앞선다.
    var isDepthSignalDelayed: Bool = false
    /// DEBUG 캡처용 고정 페이지. nil이면 크라운으로 넘긴다.
    var forcedPage: Int? = nil
    /// 세션 제어 화면(타이머 토글·랩 입력·세션 종료). 크라운 페이지 하나를 차지한다.
    @ViewBuilder var controls: () -> Controls

    @State private var page: Int? = nil
    @State private var crown: Double = 0
    /// v2.0 (2026-09, 사용자 지적): 스쿠버 화면과 같은 이유로 포커스를 명시한다 —
    ///   종료 확인 오버레이가 떴다 사라지면 크라운이 먹지 않을 수 있다.
    @FocusState private var crownFocused: Bool

    private var accent: FreediveAccent { FreediveAccent(discipline) }

    /// 제어 페이지 위치 — 수심 종목은 마지막, 수동 종목(STA/DYN/DNF)은 첫 페이지.
    private var controlsIndex: Int { discipline.usesDepthSensor ? 3 : 0 }
    /// 계기 페이지 0·1·2가 놓이는 자리.
    private func instrumentIndex(_ i: Int) -> Int { discipline.usesDepthSensor ? i : i + 1 }
    /// 기본 페이지 — 수심 종목은 계기 히어로(0), 수동 종목은 제어(0). 둘 다 결과적으로 0이지만
    /// 이유가 다르다: 수심은 잠수 감지가 자동이라 계기가 먼저이고, STA/DYN은 첫 동작이 타이머
    /// 시작이라 제어가 먼저다.
    private var defaultPage: Int { discipline.usesDepthSensor ? instrumentIndex(0) : controlsIndex }
    private var current: Int { forcedPage ?? page ?? defaultPage }
    /// 계기 페이지 번호(0·1·2). 제어 페이지면 nil.
    private var instrumentPage: Int? {
        guard current != controlsIndex else { return nil }
        return discipline.usesDepthSensor ? current : current - 1
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                if instrumentPage == nil {
                    // v1.1.7 (2026-09, 캡처 검증): 제어 화면은 하단까지 꽉 차는 버튼 도크로 끝나므로,
                    //   페이저의 페이지 점이 그 위에 겹쳐 찍혔다(START 버튼 위에 점 4개). 계기 페이지는
                    //   y 227에서 끝나 여유가 있지만 제어 페이지는 없다 → 점 밴드만큼 아래를 비운다.
                    controls()
                } else {
                    switch discipline {
                    case .depth:                        depthPages
                    case .staticApnea:                  staticPages
                    case .dynamicApnea, .dynamicNoFins: dynamicPages
                    }
                }
            }
            pageDots
            waterLockGlyph
            signalLostGlyph
        }
        .ignoresSafeArea()
        .focusable(forcedPage == nil)
        .focused($crownFocused)
        .digitalCrownRotation($crown, from: 0, through: 3, by: 1,
                              sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
        .onAppear {
            if page == nil {
                page = defaultPage
                crown = Double(defaultPage)
            }
            if forcedPage == nil { crownFocused = true }
        }
        .onChange(of: crown) { _, v in
            let p = min(3, max(0, Int(v.rounded())))
            if p != page { page = p }
        }
    }

    private var pageDots: some View {
        HStack(spacing: 5) {
            ForEach(0..<4, id: \.self) { i in
                // 제어 페이지 점은 속을 비워 계기 페이지와 구분한다(색을 더하지 않는다).
                Group {
                    if i == controlsIndex {
                        Circle().strokeBorder(i == current ? Color.white : Color.white.opacity(0.35),
                                              lineWidth: 1.2)
                    } else {
                        Circle().fill(i == current ? Color.white : Color.white.opacity(0.25))
                    }
                }
                .frame(width: i == current ? 5 : 4, height: i == current ? 5 : 4)
            }
        }
        .padding(.bottom, 3)
        .accessibilityHidden(true)
    }

    // MARK: - 단위

    /// 거리 표시 단위 — 야드 풀이면 yd(랩 × 야드 길이가 다이버가 세는 값이다).
    private var distanceSymbol: String { poolIsYards ? "yd" : "m" }
    private func distanceValue(_ meters: Double) -> Double {
        poolIsYards ? meters / 0.9144 : meters
    }
    private func distanceText(_ meters: Double) -> String {
        let v = distanceValue(meters)
        return v > 0 ? String(Int(v.rounded())) : "0"
    }
    /// 페이스 기준 구간 — 미터 풀은 50 m, 야드 풀은 50 yd.
    private var paceUnitLabel: String { poolIsYards ? "/50yd" : "/50m" }

    // MARK: - 상태줄

    /// v1.1.7 (2026-09): 히어로 상태줄은 시안에서 "FREEDIVE"로 고정돼 있었지만, 그러면 계기 페이지만
    ///   보는 다이버는 READY / 잠수 중 / 회복 중을 구분할 수 없다(제어 페이지에만 있던 정보다).
    ///   문구는 FreediveMainScreen.headerStateText와 같은 상태 판정을 쓴다 — 두 페이지가 다른 **상태**를 말하면 안 된다.
    ///   v2.1 (2026-09-22, 전체 점검): 표기 길이는 다르다. 이 상태줄은 전체 문구('Dive 12')를 쓰고, 제어 페이지는 머리글
    ///   폭(138pt) 때문에 수심 잠수 중 번호만('#12') 적는다.
    /// 잠금 표시는 상태줄 오른쪽 끝(시계 회피 폭 안)에 기호로만 둔다.
    @ViewBuilder private var waterLockGlyph: some View {
        if isWaterLockActive {
            Image(systemName: "lock.fill")
                .font(.system(size: 9, weight: .black))
                .foregroundColor(DiveColors.v5LabelGray)
                .position(x: 132, y: 18)
                .accessibilityLabel(Text("label.water_lock_on".localized))
        }
    }

    /// 신호 상실 표시 — 상태줄 오른쪽, 자물쇠 왼쪽. 값 자체의 색도 함께 바뀐다(depthValueColor).
    // 같은 자리에 신호 지연(늦음)도 그린다 — 같은 안테나 기호에서 빗금을 뺀 것(신호는 있다)을 주의색으로. 끊김이 앞선다.
    @ViewBuilder private var signalLostGlyph: some View {
        if !isDepthSignalAvailable, discipline.usesDepthSensor {
            Image(systemName: "antenna.radiowaves.left.and.right.slash")
                .font(.system(size: 9, weight: .black))
                .foregroundColor(DiveColors.fdHeart)
                .position(x: 118, y: 18)
                .accessibilityLabel(Text("freedive.alert.sensor_lost".localized))
        } else if isDepthSignalDelayed, discipline.usesDepthSensor {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 9, weight: .black))
                .foregroundColor(DiveColors.fdStatic)
                .position(x: 118, y: 18)
                .accessibilityLabel(Text("alarm.sensor_delay".localized))
        }
    }

    /// 수심 값 색 — 신호가 끊겼으면 적색으로 '스테일'임을 표시한다(제어 페이지와 같은 규칙).
    // 늦으면(5 s 넘게 새 측정 없음) 주의색 — 히어로 SURFACE 칸이 상태에 쓰는 앰버(fdStatic)다. 끊김이 앞선다.
    private var depthValueColor: Color {
        if isDepthSignalAvailable, isDepthSignalDelayed, discipline.usesDepthSensor { return DiveColors.fdStatic }
        return (!isDepthSignalAvailable && discipline.usesDepthSensor) ? DiveColors.fdHeart : .white
    }

    private var statusText: String {
        if engine.phase == .diving || engine.isManualDiveActive {
            switch discipline {
            case .depth:
                return String(format: "freedive.status.diving".localized, engine.diveCount + 1)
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
        case .depth:                        return "freedive.status.surface".localized
        case .staticApnea:                  return "sta.recovery".localized
        case .dynamicApnea, .dynamicNoFins: return "dyn.recovery".localized
        }
    }

    // MARK: - 표시 변환

    private func depthText(_ meters: Double) -> String {
        depthUnit == .feet
            ? String(format: "%.0f", UnitConversion.depthInFeet(fromMeters: meters))
            : UnitConversion.decimal(meters, fractionDigits: 1)
    }
    private var depthSymbol: String { depthUnit.symbol }
    private var tempSymbol: String { temperatureUnit.symbol }
    private var displayTemp: Int? {
        guard let c = waterTemperature else { return nil }
        return temperatureUnit == .fahrenheit
            ? Int(UnitConversion.celsiusToFahrenheit(Double(c)).rounded()) : c
    }
    // MARK: - 수면 회복 표시
    //
    // v2.0 (2026-09, 사용성 감사): 수면으로 올라온 순간 이 페이지는 방금 한 잠수를 지워 버렸다.
    //   엔진이 수면 복귀 즉시 currentDiveElapsed를 0으로 돌리므로 DIVE TIME이 0:00이 되고,
    //   MAX DEPTH는 max(현재 잠수, 세션 최대)라서 3번째 잠수 뒤에도 1번째 잠수의 숫자를 읽는다.
    //   다이버가 올라와서 가장 먼저 보고 싶은 두 숫자가 둘 다 틀린 값이었다.
    //   또 '충분히 쉬었는가'를 판단할 권장 휴식이 이 페이지에 없어, 너무 일찍 내려가도
    //   이미 하강을 시작한 뒤에 오는 진동이 유일한 피드백이었다.
    //   → 수면이고 잠수 기록이 있으면 두 셀을 **직전 잠수**로 바꾸고, SURFACE는 권장 대비로 보여준다.

    /// 수면 회복 중인가 — 잠수/홀드 진행 중이 아니고, 이번 세션에 기록된 잠수가 있다.
    private var isRecovering: Bool {
        engine.phase == .surface && !engine.isManualDiveActive && engine.diveCount > 0
    }
    /// 시도(잠수/홀드/랩)가 진행 중인가.
    ///   v2.0 (감사): DYN 히어로의 거리·랩은 랩 입력 뒤에만 존재하므로 시도 중에는 언제나
    ///   **직전** 시도의 값인데, 같은 화면의 상태줄은 "3번째 랩"처럼 진행 중인 시도를 가리켰다.
    ///   그래서 다이버가 방금 헤엄친 거리로 읽을 수 있었다 — 라벨로 구분한다.
    private var isAttemptActive: Bool {
        engine.phase == .diving || engine.isManualDiveActive
    }
    /// 계기 페이지가 보여줄 잠수 시간 — 회복 중이면 직전 잠수의 시간.
    ///   v2.0: 히어로 전용이었으나 다이얼·프로파일 페이지도 같은 값을 써야 한다.
    ///   그 두 페이지는 engine.currentDiveElapsed를 직접 읽어 회복 중 0:00을 'DIVE TIME'으로 표시했다.
    private var displayDiveElapsed: TimeInterval {
        isRecovering ? engine.lastDiveDuration : engine.currentDiveElapsed
    }
    /// 계기 페이지가 보여줄 최대 수심 — 회복 중이면 직전 잠수의 최대(세션 최대가 아니다).
    ///   v2.0: 다이얼·프로파일 페이지가 max(current, session)을 직접 계산해, 회복 중
    ///   **다른 잠수의** 최대 수심을 'MAX DEPTH'로 보여주고 있었다.
    private var displayMaxDepth: Double {
        // v2.0 (2026-09, 전체 감사): 잠수 중 분기의 max(currentDiveMaxDepth, sessionMaxDepth)는
        //   **무의미한 연산**이었다 — 엔진이 매 틱 sessionMaxDepth = max(sessionMaxDepth, currentDiveMaxDepth)로
        //   갱신하므로(FreediveStateEngine.tickDiving) 항상 sessionMaxDepth ≥ currentDiveMaxDepth이고,
        //   결과는 언제나 세션 최대다. 그래서 히어로·다이얼·프로파일 세 페이지가 잠수 중
        //   'MAX DEPTH' 라벨 아래에 **다른 잠수의** 최대 수심을 찍었다. 특히 프로파일 페이지는
        //   이번 잠수의 곡선을 그리면서 바로 아래 셀에 다른 잠수의 숫자를 적어, 한 화면에서
        //   그래프와 숫자가 어긋났다(1번 32.1 m 뒤 2번 잠수 12 m면 2.7배).
        //   바로 위 회복 분기의 주석이 같은 것을 이미 결함으로 규정하고 있었는데 이쪽만 남아 있었다.
        //   세션 최대는 별도 화면의 몫이고, 계기의 MAX DEPTH는 '지금 이 잠수'다.
        isRecovering ? engine.lastDiveMaxDepth : engine.currentDiveMaxDepth
    }
    /// 권장 휴식(초). 0이면 표시하지 않는다(첫 잠수 전에는 기준이 없다).
    private var heroRecommendedRest: TimeInterval {
        isRecovering ? engine.recommendedSurfaceInterval : 0
    }

    /// 눈금 상한 — 세션 최대 수심을 넘으면 10 m 단위로 늘린다(스쿠버 레일과 같은 규칙).
    private var depthScale: Double {
        max(40, (max(engine.currentDepth, engine.sessionMaxDepth) / 10).rounded(.up) * 10)
    }

    // MARK: - 파생값

    /// 진행 중 잠수의 평균 수심. 샘플이 없으면 직전 잠수에서, 그것도 없으면 "--".
    ///
    /// v2.1 (2026-09-22, 전체 점검): **회복 중에는 기록된 직전 잠수(subDives.last)를 먼저 읽는다.**
    ///   엔진의 진행 버퍼는 다음 잠수가 시작될 때 비워지는데, 유효성 필터에 탈락한 담금(파도·손목 담금)도
    ///   그 '시작'이었다 — 그러면 회복 화면이 2초짜리 1.2 m 곡선과 그 평균을 그리면서, 바로 옆 셀은
    ///   LAST MAX 20.0 m를 적었다. 엔진도 탈락한 잠수의 버퍼를 되돌리지만(FreediveStateEngine
    ///   preDiveSnapshot), 회복 표시는 버퍼 수명과 무관하게 '기록된 값'을 보도록 한다.
    private var avgDepthText: String {
        if let s = profileSamplesSource, s.count >= 2 {
            return depthText(s.reduce(0, +) / Double(s.count))
        }
        return "--"
    }
    private var profileSamples: [Double] {
        profileSamplesSource ?? []
    }
    /// 프로파일·평균의 단일 소스 — 회복 중이면 직전 기록 잠수, 아니면 진행 중 버퍼(없으면 직전 기록).
    private var profileSamplesSource: [Double]? {
        let recorded = engine.subDives.last?.depthSamples
        if isRecovering, let r = recorded, r.count >= 2 { return r }
        if let s = engine.currentDiveDepthSamples, s.count >= 2 { return s }
        return recorded
    }
    /// 세션 누적 거리(m) — 랩이 입력된 잠수의 실측 거리 합.
    private var sessionDistance: Double {
        engine.subDives.compactMap(\.distance).reduce(0, +)
    }
    /// v2.0 (감사): 직전 시도의 거리(m). 히어로 게이지의 상한(dynTargetDistance)이 1회 목표이므로
    ///   비교 대상도 1회 시도여야 한다. 랩은 잠수가 끝난 뒤 입력되므로 '직전 완료 시도'가 기준이다.
    private var lastRepDistance: Double {
        engine.subDives.last?.distance ?? 0
    }
    /// 직전 시도의 랩 수 — 위와 같은 기준(세션 누적은 요약 페이지가 맡는다).
    private var lastRepLaps: Int {
        engine.subDives.last?.lapCount ?? 0
    }
    /// 직전 시도의 50 m당 페이스 문자열.
    private var lastRepPaceText: String {
        guard let sub = engine.subDives.last, let d = sub.distance, d > 0.5, sub.duration > 0 else { return "--" }
        return FreediveFormat.pacePer50(distance: distanceValue(d), seconds: sub.duration) ?? "--"
    }
    private var sessionLaps: Int {
        engine.subDives.compactMap(\.lapCount).reduce(0, +)
    }
    /// 평균 페이스 — 50 m(야드 풀이면 50 yd)당 시간.
    private var avgPaceText: String {
        // v2.0 (2026-09, 전체 감사): 분자와 분모의 **모집단을 맞춘다.**
        //   종전에는 분자가 '거리가 기록된 시도의 합'인데 분모는 **모든** 시도의 시간이었다.
        //   DYN에서 거리는 랩 입력(setLapsForLastDive)으로만 생기고 입력하지 않으면 nil로 남으며,
        //   그 함수는 subDives.last만 고치므로 다음 랩이 시작되면 이전 랩의 거리는 영구히 nil이다.
        //   그 랩의 시간만 분모에 남아 평균 페이스가 실제보다 **느리게** 나왔다.
        //   이 값은 히어로와 페이스 페이지 두 곳의 AVG PACE 셀에 그대로 찍힌다.
        let measured = engine.subDives.filter { ($0.distance ?? 0) > 0.5 }
        let seconds = measured.map(\.duration).reduce(0, +)
        return FreediveFormat.pacePer50(distance: distanceValue(sessionDistance),
                                        seconds: seconds) ?? "--"
    }

    // MARK: - DEPTH

    @ViewBuilder private var depthPages: some View {
        switch instrumentPage ?? 0 {
        case 1:
            FreediveDepthDialPage(
                depth: engine.currentDepth,
                depthText: depthText(engine.currentDepth),
                maxDepthText: depthText(displayMaxDepth),
                avgDepthText: avgDepthText,
                diveElapsed: displayDiveElapsed,
                depthUnitSymbol: depthSymbol,
                maxScale: depthScale,
                depthValueColor: depthValueColor,
                showsLastDive: isRecovering
            )
        case 2:
            FreediveDepthProfilePage(
                diveElapsed: displayDiveElapsed,
                samples: profileSamples,
                maxDepthText: depthText(displayMaxDepth),
                avgDepthText: avgDepthText,
                depthUnitSymbol: depthSymbol,
                maxScale: depthScale,
                scaleBottomText: depthUnit == .feet
                    ? String(format: "%.0f", UnitConversion.depthInFeet(fromMeters: depthScale))
                    : String(Int(depthScale.rounded())),
                showsLastDive: isRecovering
            )
        default:
            FreediveDepthHeroPage(
                depth: engine.currentDepth,
                maxDepth: displayMaxDepth,
                diveElapsed: displayDiveElapsed,
                surfaceInterval: engine.surfaceIntervalElapsed,
                recommendedRest: heroRecommendedRest,
                showsLastDive: isRecovering,
                waterTemp: displayTemp,
                heartRate: heartRate,
                depthUnitSymbol: depthSymbol,
                // v2.0 (감사): 수심 레일 눈금 라벨도 사용자 단위로 — 스쿠버 레일과 같은 규칙.
                isFeet: depthUnit == .feet,
                tempUnitSymbol: tempSymbol,
                depthText: depthText(engine.currentDepth),
                maxDepthText: depthText(displayMaxDepth),
                maxScale: depthScale,
                diveCount: engine.diveCount,
                statusText: statusText,
                depthValueColor: depthValueColor
            )
        }
    }

    // MARK: - DYNAMIC

    @ViewBuilder private var dynamicPages: some View {
        switch instrumentPage ?? 0 {
        case 1:
            FreediveDynamicPacePage(
                // v2.0 (감사): 종전에는 첫 인자와 셋째 인자가 같은 avgPaceText라 46pt 히어로 판독부와
                //   하단 AVG PACE 셀이 **같은 숫자**를 두 번 찍었다. 히어로는 직전 시도 페이스로 구분한다.
                paceText: lastRepPaceText,
                lapPaces: engine.subDives.compactMap { sub -> Double? in
                    guard let d = sub.distance, d > 0.5, sub.duration > 0 else { return nil }
                    return sub.duration / distanceValue(d) * 50.0
                },
                avgPaceText: avgPaceText,
                paceUnitLabel: paceUnitLabel
            )
        case 2:
            FreediveDynamicSummaryPage(
                // v2.0 (감사): engine.currentDiveElapsed를 직접 읽어 회복 중 0:00을 찍었다.
                diveElapsed: displayDiveElapsed,
                showsLastTime: isRecovering,
                distanceText: sessionDistance > 0 ? distanceText(sessionDistance) : "--",
                bestLapText: engine.subDives.compactMap(\.distance).max().map { distanceText($0) } ?? "--",
                laps: sessionLaps,
                distanceUnit: distanceSymbol
            )
        default:
            FreediveDynamicHeroPage(
                // v2.0 (감사): 세션 누적을 1회 목표와 비교하던 것 → 직전 시도 기준으로 통일.
                distance: distanceValue(lastRepDistance),
                distanceText: lastRepDistance > 0 ? distanceText(lastRepDistance) : "--",
                diveElapsed: displayDiveElapsed,
                avgPaceText: avgPaceText,
                heartRate: heartRate,
                laps: lastRepLaps,
                // v2.0 (감사): 거리·랩은 시도 중이면 직전 시도의 값, 시간은 회복 중이면 직전 시도의 값.
                //   상태줄이 진행 중인 시도를 가리키므로 라벨이 그 차이를 말해야 한다.
                showsLastRep: isAttemptActive,
                showsLastTime: isRecovering,
                // v1.1.7: 상한은 사용자가 설정한 목표 거리. 종전에는 현재 거리를 25 단위로 올림해
                //   상한으로 썼기 때문에 게이지가 언제나 꽉 찬 채였다 — 진행률을 전혀 나타내지 못했다.
                // v2.1 (2026-09-22, 전체 점검): 그때 남긴 `max(…, 25)` 하한도 목표를 지어냈다 — 10~20 m/yd
                //   목표(설정 범위 10~300)가 25로 올라가 목표 도달 시 막대가 60%만 찼다. 설정값 그대로 쓴다.
                targetDistance: FreediveDisplayRules.dynGaugeMax(targetDisplay: dynTargetDisplay),
                statusText: statusText,
                distanceUnit: distanceSymbol,
                paceUnitLabel: paceUnitLabel
            )
        }
    }

    // MARK: - STATIC

    @ViewBuilder private var staticPages: some View {
        switch instrumentPage ?? 0 {
        case 1:
            FreediveStaticHeartPage(
                // v1.1.7: 이 페이지의 그래프는 '지금 홀드'의 심박이다. 최저값도 같은 구간에서 뽑는다 —
                //   종전에는 세션 전체 최저를 썼기 때문에, 그래프가 보여주지 않는 다른 홀드의 값이
                //   현재 값처럼 크게 적혀 있었다.
                // v2.1 (2026-09-22, 전체 점검): 계열이 비면(첫 홀드 전·홀드 첫 1초) `--`다. 종전에는 실시간 심박으로
                //   대체해 지금 값이 'LOWEST HR'·'AVG HR'이라는 측정 통계처럼 찍혔다(실시간 값은 홀드 페이지 HR 셀).
                lowestHR: FreediveDisplayRules.lowestHeartRate(engine.heartRateSeries),
                series: engine.heartRateSeries,
                avgHR: FreediveDisplayRules.averageHeartRate(engine.heartRateSeries),
                // v2.0 (감사): 회복 중에도 hrBuffer는 방금 한 홀드의 것인데(다음 홀드 시작에서 비운다)
                //   경과만 0으로 떨어져, 가득 찬 그래프의 x축이 0:00으로 붕괴했다.
                elapsed: displayDiveElapsed
            )
        case 2:
            FreediveStaticSessionPage(
                // v1.1.7: '계획 횟수'라는 설정은 존재하지 않는다. 종전의 diveCount+2는 화면이 지어낸
                //   목표였고, 다이버가 자기 계획이 아닌 숫자를 향해 반복하게 만든다. 완료 횟수만 쓴다.
                completed: engine.diveCount,
                restTime: engine.surfaceIntervalElapsed,
                totalTime: engine.subDives.map(\.duration).reduce(0, +) + engine.currentDiveElapsed
            )
        default:
            FreediveStaticHoldPage(
                // v2.0 (감사): 홀드가 끝나는 순간 경과가 0으로 돌아가, 다이버가 숨을 쉬고
                //   시계를 보는 바로 그때 0:00과 빈 링이 떴다 — 방금 한 홀드가 사라졌다.
                elapsed: displayDiveElapsed,
                showsLastHold: isRecovering,
                // v1.1.7: 링 한 바퀴는 사용자가 설정한 STA 목표 시간이다(종전 고정 300초는 임의값).
                targetSeconds: TimeInterval(max(staTargetSeconds, 30)),
                heartRate: heartRate,
                startHR: engine.startHeartRate
            )
        }
    }
}

#endif
