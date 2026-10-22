//
//  SensorLostHoldPolicy.swift
//  watch Watch App
//
//  v2.0.1 (2026-09, 감사 3라운드 · 오너 결정 #1·#2) — 센서 경고 화면의 **판정**만 모은 순수 함수.
//  뷰(DiveMainView)는 이 결과대로 그리기만 한다. 테스트는 여기서 전 조합을 고정한다.
//

import Foundation

/// 스쿠버 경로에서 액션 버튼(또는 Siri DivingIntent — 같은 알림)이 할 일.
enum ActionButtonScubaRoute: Equatable {
    /// 센서 상실 hold — 오버레이만 접고 편다. hold·햅틱·SENSOR LOST는 유지.
    case toggleSensorLostHoldOverlay
    /// 수중 재부팅 복구 대기(≤15 s) — 아무것도 하지 않는다. Ready로 빠지면 복구 중인 다이브를 덮는다.
    case ignoreDuringUnderwaterRecovery
    case dropMarker
    case startDiveFromReady
    case enterReady

    /// 순서가 계약이다: hold와 복구 대기는 **isDiving == false인 살아 있는 다이브**라 isDiving/isReadyMode보다 먼저 본다.
    static func route(sensorLostHoldActive: Bool, pendingUnderwaterRecovery: Bool,
                      isDiving: Bool, isReadyMode: Bool) -> ActionButtonScubaRoute {
        if sensorLostHoldActive { return .toggleSensorLostHoldOverlay }
        if pendingUnderwaterRecovery { return .ignoreDuringUnderwaterRecovery }
        if isDiving { return .dropMarker }
        if isReadyMode { return .startDiveFromReady }
        return .enterReady
    }
}

/// V5 알람 원인 칩에 무엇을 띄울지.
enum AlarmCauseChipPolicy {
    enum Kind: Equatable { case sensorLostHold, ceilingViolation, engineAlarm, actionableWarning, cnsCritical, sensorDelay, battery, aux, cnsCaution, none }

    /// 칩 코드는 다른 원인 코드(ASCENT · SAFETY STOP · PPO₂)와 같은 **비로컬라이즈 다이브 약어**다.
    ///   기존 번역 alarm.sensor_delay 는 14개 로케일 중 8개가 칩(9pt · 최대 92pt)에 들어가지 않는다 —
    ///   de 'SENSORVERZÖGERUNG' 109pt, pl 'OPÓŹNIENIE CZUJNIKA' 110pt 는 축소 하한에서도 말줄임이 난다.
    static let sensorDelayCode = "SENSOR DELAY"
    static let sensorLostCode = "SENSOR LOST"

    /// 천장 위반(CRITICAL)은 감압 필요(WARNING)와 **같은 AlarmType.deco** 다. 그래서 칩이 두 상태에
    ///   똑같은 'DECO' + 위를 가리키는 화살표를 그렸고, 주황이 빨강으로 바뀌는 것만이 유일한 차이였다.
    ///   V5 는 상단 배너를 끄므로(alarm.ceiling_violation = "CEILING — DO NOT ASCEND" 문장은 레거시
    ///   배너 전용) '천장 위에 있다'를 말하는 표면이 다섯 크라운 페이지 어디에도 없었다(2.0.1 / 라이브 148).
    ///   오너 결정(2026-09-18): 전용 코드 'CEILING ↓'(빨강), 일반 DECO 칩보다 위.
    ///   · 9자라 V5AlarmCauseChip 의 `code.count <= 12` 를 지켜 아이콘이 붙는다.
    ///   · 9pt heavy · kern 0.2 실측 49.7pt — 히어로 칩 텍스트 예산(102 − 여백 10 − 아이콘 12 − 간격 3
    ///     = 77pt) 안이다. 비교: 이미 배송 중인 'SENSOR DELAY' 가 75.1pt.
    ///   · 코드에 화살표를 넣는 것은 40m 한계 칩(alarm.depth_limit_fmt, 당시 "%@ ASCEND↑")과 같은 관용이었다 —
    ///     (2.2 통합 w2: 그 칩은 오너 §3 문구 규칙으로 "%@ SHALLOWER"가 됐다 — 화살표 없이 행동 낱말만. CEILING ↓는 그대로다.)
    ///     칩은 V5 의 유일한 알람 시각 채널이라 상태('CEILING')보다 행동('↓')이 먼저 읽혀야 하고,
    ///     VoiceOver 는 아이콘을 무시하고 코드만 읽으므로(accessibilityLabel(Text(code))) 코드가 방향을
    ///     들고 있어야 한다.
    ///   · 아이콘의 화살표와 겹치지만 의도적이다. arrow.down.to.line 은 감압 필요의 arrow.up.to.line 을
    ///     뒤집은 짝이라 DECO → CEILING 전이가 '방향이 뒤집혔다'로 읽힌다.
    ///   ASCENT · PPO₂ · SENSOR LOST 와 같은 비로컬라이즈 다이브 코드다(새 문자열 키 없음).
    static let ceilingViolationCode = "CEILING ↓"
    static let ceilingViolationIcon = "arrow.down.to.line"

    /// v2.2 (lane B): CNS% 산소 노출 알람(80 % 주의 · 100 % 치명)의 칩. ASCENT · PPO₂ 와 같은 비로컬라이즈 다이브 코드다
    ///   (CNS는 국제 공통 약어 — 문장 alarm.cns_warning / alarm.cns_critical 은 종료 확인창의 알람 행과, 치명이면 클래식 배너가 쓴다).
    ///
    ///   **순위** — 다이브 중 CNS는 줄지 않아 한 번 걸리면 수면까지 남는 '배경' 상태다. 그래서 두 임계가 다른 칸에 앉는다:
    ///   · 100 %(치명): **전용 칸 `cnsCritical`**(v2.2 cns 레인) — engineAlarm 아래(래치 중에는 배터리 치명·danger aux 아래 —
    ///     choose 주석), SENSOR DELAY 위. 다이브 끝까지 남는다:
    ///     엔진 래치(AlarmEngine.cnsCriticalLatched)에서 파생되므로 수면 게이트(1 m 미만·surfacing)와 안전정지 배너가 배너를
    ///     가져간 동안에도 사라지지 않는다('잠깐 떴다 사라지는 경고' 금지 — 오너 결정 §3). engineAlarm 칸은 CNS를 받지 않는다
    ///     (topAlarmQualifiesForEngineSlot) — 최상위 알람이 CNS 치명이면 이 칸으로 온다. 최상위가 다른 원인의 치명(PPO₂·천장·
    ///     급상승·수심 한계·센서 상실 — alarmPriority에서 CNS는 -1)이면 engineAlarm 칸이 그 원인을 보인다. 레벨 우선이라
    ///     다른 원인의 **경고**가 CNS 치명을 밀어내지는 않는다(최상위가 CNS 치명이다). 예외는 래치 **뒤에** 새로 뜬 행동 가능한 경고다
    ///     (`actionableWarning` — `latchWarningPreemptionEnabled = true`, 오너 추가 결정 2 #1, 2026-09-27): 그 경고가 활성인 동안만
    ///     칩을 가져가고, 해제되면 'CNS 100%'가 돌아온다 — choose 주석. 색은 고정 빨강.
    ///   · 80 %(caution): **가장 낮은 칸 `cnsCaution`** — aux 아래. 다른 원인(엔진 경고·SENSOR DELAY·배터리·aux)이 칩을
    ///     원하지 않을 때만 주황 'CNS'가 뜬다. 종전(warning)에는 engineAlarm 칸을 다이브 끝까지 붙잡아 SENSOR DELAY·
    ///     배터리·aux 칩이 끝까지 사라지고 그 햅틱들이 화면 없이 울렸다(리뷰 블로커 2026-09-27). caution 끼리의 비교라
    ///     'caution 이 warning 을 이기지 않는다'(오너 조건)도 그대로다.
    static let cnsCode = "CNS"
    static let cnsIcon = "brain.head.profile"

    /// v2.2 (cns 레인, 오너 결정 2026-09-27 §3): CNS 100 % 칩의 1차 문구 — 'ASCEND'를 쓰지 않는다(감압 의무 중 정지를 무시하고
    ///   올라가라는 뜻으로 읽힐 수 있다). 2차 문구 'REDUCE PPO₂ WHEN SAFE'는 칩(최대 98pt)에 들어가지 않아 문장
    ///   alarm.cns_critical(클래식 배너·종료 확인창·VoiceOver)이 싣는다. 비로컬라이즈 다이브 코드(ASCENT · PPO₂와 같은 관용) —
    ///   '100%'는 임계의 이름이지 현재 값이 아니다(현재 값은 가스 페이지의 CNS 칸이 빨강으로 보여 준다).
    static let cnsCriticalCode = "CNS 100%"

    /// CNS 100 % 래치 중에 '래치 뒤에 새로 뜬 행동 가능한 경고'(아래 목록 · STOP MISSED)가 칩을 가져가게 하는 게이트.
    ///   2.2 통합 w1에서 만들고(cns 레인이 올린 질문에 오케스트레이터가 낸 답) 오너 결정 전까지 꺼 두었다가,
    ///   **오너 추가 결정 2 #1(2026-09-27, "전부 권장대로")로 켰다**: 래치 뒤에 새로 뜬 급상승·NDL·ppO₂ 1.4 경고와 STOP MISSED가
    ///   **활성인 동안** 칩을 가져가고, 해제되면 'CNS 100%' 칩이 돌아온다. 수심 한계 경고는 칩을 가져가지 않는다(아래 목록).
    ///   래치의 나머지 — 래치 자체, 배너 레벨(수심 숫자 빨강), 가스 페이지의 빨간 CNS 값, 5분 재알림 — 는 이 게이트와 무관하게 그대로다
    ///   (오너 §3 '수치/경고 chip/핵심 indicator를 빨강으로 지속'은 칩이 잠시 경고에 자리를 내준 동안에도 빨간 값·지표가 지킨다).
    ///   false로 되돌리면 cns 레인의 레벨 우선 동작(래치 칸은 hold·천장·다른 원인의 치명·배터리 치명·danger aux만 이긴다)이다 — 오너 결정이 필요하다.
    ///   운영 호출부는 이 값을 넘기지 않는다 — choose의 기본 인자가 이 값이다
    ///   (CnsLatchActionableWarningTests가 값·기본 인자·호출부를 소스로 고정한다).
    static let latchWarningPreemptionEnabled = true

    /// CNS 100 % 래치 중에도 칩을 가져가는 '지금 행동할 수 있는' 엔진 경고 원인(게이트 latchWarningPreemptionEnabled — 켜짐) —
    ///   순서가 둘 이상일 때의 순위다(ppO₂ > 급상승 > NDL, 엔진 alarmPriority와 같은 방향). 감압 필요 WARNING(의무 자체 — 빨간
    ///   NDL 0·STOP AT이 계속 알린다)과 안전정지 일시중지(자체 배너)는 넣지 않았다.
    ///   **수심 한계 경고(38 m)도 넣지 않는다(비평 2026-09-27).** 그 칩 코드는 당시 alarm.depth_limit_fmt('%@ ASCEND↑', de '%@ AUFSTEIGEN↑')라,
    ///   넣으면 CNS 치명 중 유일한 원인 표시가 상승 동사가 됐다 — 오너 §3의 'ASCEND' 금지와 같은 우려였다. 2.2 통합 w2에서 문구는
    ///   '%@ SHALLOWER'로 바뀌었고, **오너 추가 결정 2 #1이 '수심 한계 경고는 칩을 가져가지 않는다'로 확정했다**. 수심 한계 자체는 래치 중에도
    ///   종전대로 보인다: 39.5 m 치명은 engineAlarm 칸(다른 원인의 치명)이, 40 m danger aux('Depth limit')는 auxAlarmIsDanger가 가져간다.
    static let latchPreemptingWarningTypes: [AlarmType] = [.ppo2, .ascentRate, .ndl]

    /// 래치가 선 뒤(activatedAt ≥ latchedAt)에 활성화된, 행동 가능한 **경고** 레벨 알람 — 없으면 nil. 칩에 쓰이는 것은
    ///   latchWarningPreemptionEnabled가 켜져 있을 때다(choose — 오너 추가 결정 2 #1로 켜짐). 경고 레벨만이다: caution은 치명을 이기지
    ///   않는다(오너 조건은 'caution이 warning/critical을 이기면 안 된다'이다 — choose 주석). 경고가 치명 칩을 잠시 가져가는 것은 그 조건
    ///   밖이라 오너가 따로 정했다(추가 결정 2 #1). 다른 원인의 치명은 이미 engineAlarm 칸이 맡는다.
    ///   **더 새로운 것만** — 래치 전부터 켜져 있던 경고(ppO₂ 1.4 경고로 CNS가 쌓여 100 %에 닿은 경우)는 새로 뜬 치명보다 오래됐다.
    ///   여럿이면 latchPreemptingWarningTypes 순위, 같으면 더 새것.
    static func actionableWarningNewerThanCnsLatch(_ alarms: [ActiveAlarm], latchedAt: Date?) -> ActiveAlarm? {
        guard let latchedAt else { return nil }
        func rank(_ t: AlarmType) -> Int { latchPreemptingWarningTypes.firstIndex(of: t) ?? Int.max }
        return alarms
            .filter { $0.level == .warning && latchPreemptingWarningTypes.contains($0.type) && $0.activatedAt >= latchedAt }
            .min { a, b in rank(a.type) != rank(b.type) ? rank(a.type) < rank(b.type) : a.activatedAt > b.activatedAt }
    }

    /// 래치 중에도 칩을 가져가는 aux 코드(게이트 latchWarningPreemptionEnabled — 켜짐) — 'STOP MISSED'(안전정지 미완료, warn)만.
    ///   저수온(warn)·목표(info)는 행동을 요구하지 않고, 수심 한계·수면 감압 위반(danger)은 auxAlarmIsDanger로 이미 그 위다(게이트와 무관).
    static let latchPreemptingAuxCodes: Set<String> = [SafetyStopIncompleteCue.v5ChipCode]
    static func auxIsActionableWarning(text: String) -> Bool { latchPreemptingAuxCodes.contains(text) }

    /// SENSOR DELAY 표시 여부 — AlarmEngine 의 caution 센서 규칙이 **활성인가**. 햅틱을 낸 바로 그 상태다.
    static func sensorDelayActive(_ alarms: [ActiveAlarm]) -> Bool {
        alarms.contains { $0.type == .sensor && $0.level == .caution }
    }

    /// v2.2 (lane B 리뷰): CNS 80 %(caution) 규칙이 **활성인가** — 햅틱을 낸 바로 그 상태(sensorDelayActive 와 같은 관용).
    static func cnsCautionActive(_ alarms: [ActiveAlarm]) -> Bool {
        alarms.contains { $0.type == .cns && $0.level == .caution }
    }

    /// engineAlarm 칸에 들어갈 수 있는 최상위 알람인가. **CNS는 어느 레벨도 아니다.**
    ///   · caution — 그 칸은 warning 이상 배너(안전정지 일시중지의 warning 배너 포함)와 짝지어 열리는데, 그때 최상위 알람이
    ///     CNS caution 이면 칸이 CNS 를 warning 처럼 올려 SENSOR DELAY·배터리·aux 를 누른다. 언제나 cnsCaution 칸(가장 낮은)으로 간다.
    ///   · critical(v2.2 cns 레인) — 전용 칸 cnsCritical 이 래치에서 보인다('CNS 100%'). engineAlarm 칸으로 오면 코드가 'CNS'가
    ///     되고, 안전정지 배너가 배너를 가져간 동안에는 칩이 통째로 사라졌다.
    static func topAlarmQualifiesForEngineSlot(_ top: ActiveAlarm?) -> Bool {
        guard let top else { return false }
        return top.type != .cns
    }

    /// v2.2 (cns 레인): 클래식 배너가 지금 CNS 100 %를 싣고 있는가 — 그때는 클래식에 CNS 칩을 겹쳐 그리지 않는다
    ///   (배너가 문장 전체를 싣는다). 안전정지 배너·수면 소거로 배너가 CNS를 싣지 않는 동안에는 칩이 대신 남는다.
    static func classicBannerCarriesCnsCritical(bannerLevel: AlarmLevel, topAlarm: ActiveAlarm?) -> Bool {
        bannerLevel == .critical && topAlarm.map { $0.type == .cns && $0.level == .critical } == true
    }

    /// 천장 위반 **지시**를 띄울 것인가 — deco 룰의 critical 이 활성이고, 다이버가 아직 물속인가.
    ///
    ///   레벨·타입 **두 항이 모두 필요하다.** `.deco` 를 빼면 급상승·PPO₂·센서 상실 같은 아무 critical 에도
    ///   빨간 '내려가라'가 뜨고(없는 천장으로 하강 지시 — 부상 방향), `.critical` 을 빼면 규정대로 상승 중인
    ///   감압 다이버에게 하강을 지시한다. AlarmEngine 의 CRITICAL deco 룰은 천장 위반 하나뿐이다
    ///   (전 룰 중 (.deco, .critical) 은 1개).
    ///
    ///   **물 밖 증거가 있으면 무조건 false.** 수면 감압 경보는 phase == .surfacing 또는
    ///   sensorManager.scubaSurfaceExitEvidence 에서 10초 주기로 반복되는데(DiveMainView tick1s),
    ///   필터가 1.0~1.2 m 에 고착되면 FSM 은 .diving 에 머물고 AlarmEngine 의 1.0 m 게이트는 통과하므로
    ///   천장 위반 critical 이 **물 밖에서도 활성**이다(빌드 147 수영장 필드 상태, 2026-09-13 자동 종료 결정).
    ///   그 상태에서 'CEILING ↓' 는 수면에 올라온 다이버에게 재하강을 지시하는 셈이라, 생략감압 표준 절차
    ///   (수면 지원·산소 없이 재하강 금지)와 정면으로 어긋난다. 이때 칩은 종전대로 빨간 'DECO' 로 남고
    ///   (engineAlarm 경로), 반복 .failure 햅틱·DECO VIOLATION aux 칩·surfacedWithDecoObligation 래치는
    ///   전부 그대로다 — **경고를 지우는 게 아니라 틀린 지시를 안 찍는 것**이다.
    ///   한계: CM 이 죽었거나 Motion & Fitness 가 거부되면 증거는 false 다('침묵은 증거가 아니다' — 설계).
    ///
    ///   AlarmEngine 은 한 줄도 손대지 않는다 — 햅틱·배너·우선순위 테이블·감압 계산 전부 불변이고,
    ///   칩은 엔진이 이미 내놓은 활성 알람에서 파생될 뿐이다(sensorDelayActive 와 같은 관용).
    static func ceilingViolationActive(_ alarms: [ActiveAlarm], outOfWaterEvidence: Bool) -> Bool {
        guard !outOfWaterEvidence else { return false }
        return alarms.contains { $0.type == .deco && $0.level == .critical }
    }

    /// 우선순위: SENSOR LOST(hold) > CEILING ↓(천장 위반) > 엔진 알람(warning 이상, CNS 제외) > [래치 중에만: 배터리 치명 > danger aux]
    ///   > CNS 100 %(래치, v2.2 cns 레인) > SENSOR DELAY(caution) > 배터리 > aux > CNS caution(80 %, v2.2 — 다이브 끝까지 남는 배경
    ///   상태라 가장 아래. cnsCode 주석). CNS 100 %는 치명이라 모든 caution 칸(SENSOR DELAY·배터리·aux·CNS 80 %) 위다.
    ///   caution 이 warning/critical 을 이기면 안 된다(오너 조건). hold 는 isDiving == false 에서도 표시한다.
    ///
    ///   **hold 가 천장 위반보다 먼저인 이유** — 그 화면은 수심과 수심 파생값(NDL·TTS·상승·STOP)을 전부
    ///     '--'로 그린다(depthReadingsUnavailable). 화면이 수심 인쇄를 거부하는데 칩만 그 수심에서 나온
    ///     '내려가라'를 말할 수는 없다. 이것이 이 순서의 경계다.
    ///   같은 이유로 **수중 재부팅 복구 대기**도 천장 칩을 내지 않는다 — 그 구간은 isDiving == false 라
    ///     AlarmEngine.tick 이 clearAll() 하고 여기서도 `guard isDiving` 이 .none 을 돌려준다(전 조합 표가 고정).
    ///
    ///   **SENSOR DELAY(caution)와 hold 전 SENSOR LOST(critical)는 천장 위반을 누르지 못한다** —
    ///     오너 결정(2026-09-18)이며 의도적이다. 칩은 지시문이고 수심이 낡았을 수 있다는 지적은 맞지만:
    ///     (1) 천장 룰은 일부러 bypassSnapDepth(surface snap 미적용 Kalman 출력)로 판정한다. 센서가
    ///         나빠져도 죽지 않도록 v4.0.8 S1 에서 그렇게 만든 알람인데, 표시 쪽에서 '수심을 못 믿겠다'며
    ///         지시를 지우면 그 설계를 절반 되돌리는 셈이다.
    ///     (2) 낡은 수심이 만들 수 있는 오차는 '이미 지나간 위반'뿐이다(sustain 2s, clear 는 천장+0.5m).
    ///         그 경우에도 하강은 보수적이고, 반대 실수 — 천장 위에 있는데 말해주지 않는 것 — 이 부상 방향이다.
    ///     (3) hold 화면과 달리 그 화면은 여전히 수심 숫자를 (빨갛게 펄스하며) 찍는다. 칩이 화면에 있는
    ///         값과 모순되지 않는다.
    ///     이 상태에서 SENSOR DELAY 칩이 가려지는 것은 **종전과 같다** — 오늘도 deco critical 이 칩을
    ///     가져간다(alarmPriority: deco 4 ≫ sensor 0). 바뀌는 것은 글자뿐이다.
    ///   **물 밖에서는 아예 이 종류가 오지 않는다** — ceilingViolationActive(_:outOfWaterEvidence:) 가
    ///     걸러, 칩은 종전대로 빨간 'DECO'(engineAlarm)로 남는다. 근거는 그 함수 주석에.
    ///
    ///   **천장 위반이 다른 엔진 알람보다 먼저인 이유** — topPriorityAlarm 은 같은 critical 끼리
    ///     활성화 **순서**로 갈린다(alarmPriority 에서 deco 와 ppo2 가 둘 다 4, addAlarm 은 활성화 순서로
    ///     append, max(by:) 는 동률에서 앞선 것을 남긴다). 먼저 뜬 PPO₂ critical 이 뒤에 뜬 천장 위반을
    ///     이겨 칩이 'PPO₂' 로 남을 수 있었다. 천장 위반은 이 앱에서 유일하게 '내려가라'를 말하는 원인이라
    ///     그 자리를 못 내준다. 실사용 동시 발생은 사실상 불가능하다 — 위반은 정의상 수심 < 천장이고
    ///     천장은 보통 ≤12m 라, 위반 수심의 ppO₂ 는 천장에서보다 더 낮다. ASCENT·NDL·SAFETY STOP·
    ///     DEPTH LIMIT 은 alarmPriority 상 이미 deco 아래라 실제 표시가 바뀌지 않는다.
    ///
    ///   **CNS 100 % 래치가 서 있는 동안 그 위로 올라가는 두 치명 신호**(v2.2 cns 레인 리뷰) — 래치는 수면 게이트에서도
    ///     서 있으므로, 래치 칸이 그 둘보다 위면 다이브 끝까지 그 원인을 말할 자리가 없다. 둘 다 강한 `.failure` 햅틱과 함께
    ///     새로 뜨는 상태라 '더 높은 위험 상태가 새로 발생하면 즉시 별도 알림'(오너 결정 §3)에 해당한다:
    ///   · `batteryCriticalShown` — 배터리 ≤ 5 %(빨강, 다이브 끝까지 유지, 30초마다 `.failure` × 4). 계기가 곧 꺼진다는 뜻이라
    ///     백업 전환이 먼저다. CNS 100 %는 수심 숫자(배너 레벨)와 가스 페이지 CNS 값의 빨강으로 남는다.
    ///   · `auxAlarmIsDanger` — danger 종류의 aux 칩(수면 감압 위반 'DECO VIOLATION' — 10초마다 `.failure`, 40 m 수심 한계).
    ///     수면 감압 위반은 수면 게이트가 엔진 알람을 모두 지운 뒤라 그 햅틱의 **유일한** 원인 표시다 — 래치 칸이 그 위였을 때는
    ///     10초마다의 `.failure`가 'CNS 100%' 칩 아래에서 울렸다(2.2(154)에서는 수면 게이트가 CNS 치명을 지워 이 칩이 보였다).
    ///     5초 뒤 aux가 내려가면 칩은 다시 'CNS 100%'다.
    ///   순서는 2.2 이전의 '배터리 > aux'를 그대로 둔다(배터리 치명 > danger aux > CNS 100 %). **래치가 없을 때는 두 입력이 아무것도
    ///   바꾸지 않는다** — 2.2 이전 순서(SENSOR DELAY > 배터리 > aux)와 기존 조합표가 그대로다.
    ///
    ///   **래치 뒤에 새로 뜬 행동 가능한 경고는 활성인 동안 칩을 가져간다(오너 추가 결정 2 #1, 2026-09-27 — 출하 동작,
    ///     `latchWarningPreemption` 기본값 = `latchWarningPreemptionEnabled` = true).** 레벨 우선만이면 래치가 서 있는 동안 최상위는 늘
    ///     CNS 치명이라, 너무 빨리 올라가는 다이버가 햅틱만 느끼고 칩에는 'CNS 100%'만 봤다(V5는 칩이 유일한 원인 표시, 클래식 배너는
    ///     최상위 문장에 묶인다). 래치 **뒤에** 활성화된 엔진 경고(급상승·NDL·ppO₂ 1.4 — `actionableWarningNewerThanCnsLatch`,
    ///     수심 한계는 제외 — 그 주석)와 'STOP MISSED' aux(`auxAlarmIsActionableWarning`)가 **활성인 동안** 칩을 가져가고, 해제되면
    ///     'CNS 100%'가 돌아온다. 순서: 배터리 치명 > danger aux > 새 엔진 경고 > STOP MISSED > CNS 100 %. 래치의 나머지(래치·배너 레벨·
    ///     가스 페이지 CNS 값·5분 재알림)는 그대로다. 래치가 없으면 두 입력은 아무것도 바꾸지 않는다.
    ///   **그 밖의 경고 레벨은 여전히 래치 아래다.** 배터리 10·20 %, 저수온(warn aux), 래치 **전부터** 켜져 있던 경고, 목록 밖 엔진 경고
    ///     (수심 한계 경고·감압 필요 WARNING·안전정지 일시중지)는 햅틱과 각자 값의 색으로 보인다. 게이트를 false로 되돌리면 새 입력 두 개가
    ///     아무것도 바꾸지 않는 cns 레인의 레벨 우선 동작이다 — 되돌리는 것은 오너 결정이고, 이 주석과 CnsLatchActionableWarningTests의
    ///     게이트 고정을 함께 고친다.
    ///
    ///   `cnsCautionActive`·`cnsCriticalLatched`·`batteryCriticalShown`·`auxAlarmIsDanger` 는 기본값 false 다 — 2.2 이전 조합표
    ///   테스트가 그대로 돈다. 운영 호출부(DiveMainView.v5CauseChipInfo)는 반드시 넘긴다(CnsAlarmTests·CnsCriticalPersistenceTests 가
    ///   소스로 고정).
    static func choose(isDiving: Bool, sensorLostHoldActive: Bool, ceilingViolationActive: Bool,
                       engineAlarmAtLeastWarning: Bool,
                       sensorDelayActive: Bool, batteryWarningShown: Bool, auxAlarmPresent: Bool,
                       cnsCautionActive: Bool = false,
                       cnsCriticalLatched: Bool = false,
                       actionableWarningNewerThanCnsLatch: Bool = false,
                       auxAlarmIsActionableWarning: Bool = false,
                       latchWarningPreemption: Bool = AlarmCauseChipPolicy.latchWarningPreemptionEnabled,
                       batteryCriticalShown: Bool = false,
                       auxAlarmIsDanger: Bool = false) -> Kind {
        if sensorLostHoldActive { return .sensorLostHold }
        guard isDiving else { return .none }
        if ceilingViolationActive { return .ceilingViolation }
        if engineAlarmAtLeastWarning { return .engineAlarm }
        if cnsCriticalLatched {
            if batteryWarningShown && batteryCriticalShown { return .battery }
            if auxAlarmPresent && auxAlarmIsDanger { return .aux }
            if latchWarningPreemption {
                if actionableWarningNewerThanCnsLatch { return .actionableWarning }
                if auxAlarmPresent && auxAlarmIsActionableWarning { return .aux }
            }
            return .cnsCritical
        }
        if sensorDelayActive { return .sensorDelay }
        if batteryWarningShown { return .battery }
        if auxAlarmPresent { return .aux }
        if cnsCautionActive { return .cnsCaution }
        return .none
    }
}

/// 센서 상실 hold의 N₂ 보상이 쓸 **수면 기압(pAtm)** 판정.
///
/// hold는 정의상 수중 재부팅 복구 타임아웃에서만 들어온다(DiveSessionController.checkRecoveryTimeout).
/// 그 경로는 performDiveStartInitialization도 onDiveResume도 거치지 않으므로, 뷰모델의
/// diveSurfacePressureBar는 이 다이브의 고도 보정값이 아니라 **DiveViewModel 초기화값 1.0**이다.
/// 이 다이브가 실제로 돌던 값은 시작 시 영속된 diveSession.surfacePressureBar에 남아 있다
/// (adoptDeferredSurfacePressureIfNeeded의 늦은 채택도 같은 키를 갱신한다).
///
/// DecoEngine의 증명대로 `pAtm ≤ 1.0 ⇒ 임계값 단조 하강 ⇒ NDL 비증가`다. 실제보다 **큰** pAtm을
/// 쓰면 천장이 얕아지고 감압 의무가 사라진다 — 비보수 = 부상 방향. 그래서 두 값 중 **낮은 쪽**만
/// 쓴다: 영속값이 없거나(0) sanity 밖이면 현재 값 그대로라 기존 동작과 같다.
enum SensorLostHoldSurfacePressure {

    /// 이 키의 두 쓰기 지점(다이브 시작 스냅샷·늦은 채택)이 쓰는 것과 같은 sanity 윈도우.
    ///   읽는 쪽도 다시 걸어, 손상된 defaults 한 줄이 천장을 지어내지 못하게 한다.
    static let sanityRange: ClosedRange<Double> = 0.6...1.1

    /// - Parameters:
    ///   - current: 뷰모델이 들고 있는 값(복구 경로에서는 초기화값 1.0)
    ///   - persistedBar: diveSession.surfacePressureBar (미기록이면 0)
    /// - Returns: 두 값 중 낮은 쪽(≤ 1.0 클램프). 절대 current보다 커지지 않는다 — 비보수 방향 차단.
    static func resolve(current: Double, persistedBar: Double) -> Double {
        let base = (current.isFinite && current > 0) ? min(current, 1.0) : 1.0
        guard sanityRange.contains(persistedBar) else { return base }
        return min(base, min(persistedBar, 1.0))
    }
}
