//
//  FreediveThresholds.swift
//  DiveComputer (Watch)
//
//  v1.2 (2026-06): 프리다이빙 전용 임계값.
//  스쿠버(DiveThresholds)와 분리 — 프리다이브는 1~2m/s 톱니파 + 짧은(초~분) 잠수 + 수면 정지가
//  특징이라 스쿠버의 긴-단일-잠수 튜닝(1.4m 진입·180초 자동종료 등)을 그대로 쓰면 오작동한다.
//
//  ⚠️ 아래 값들은 합리적 초기값이며 Apple Watch Ultra 실수중 데이터로 반드시 검증·튜닝해야 한다.
//     (시뮬레이터엔 CMWaterSubmersionManager가 없어 임계값 튜닝 불가 — 로직만 debugDepth로 검증)
//

import Foundation

/// 순수 불변 임계값 모음 — 비-MainActor 복구/테스트에서도 안전하게 읽을 수 있다.
nonisolated enum FreediveThresholds {

    // MARK: - Feature Gate

    /// 프리다이브 기능 출시 게이트.
    /// v1.1.5 (2026-07-12, 사용자 결정): false — 디자인/완성도 미흡 판단으로 1.1.5는 스쿠버 전용 출시.
    ///   프리다이빙은 디자인 정리 + Ultra 실수중 검증(FREEDIVE_FIELD_TEST.md §1–§7, §5-b/c/d) +
    ///   다이빙의학 자문(§7-c) 후 향후 버전에서 활성화한다.
    ///   엔진·세션 복구·설정 체인·데이터 체인은 코드 완성 상태(워치 테스트 117 유지) — true 전환 즉시 재노출.
    ///   CloudKit Production 스키마는 2026-07-12 배포 완료(§7-b) — 게이트와 무관하게 유효(재작업 불필요).
    /// false: 모드 선택에서 프리다이브 숨김 + 잔존 프리다이브 설정은 스쿠버로 강제 복귀 + 수신 clamp.
    /// ⚠️ iPhone 미러(AppConfig.freediveEnabled)와 항상 동일 값으로 유지할 것.
    ///
    /// v1.1.7 (2026-09, 오너 결정): **true**로 전환. 오너 시안의 계기 화면 9장(DEPTH/DYNAMIC/STATIC
    ///   × 3페이지)을 구현하고, 엔진에 심박 추적을 추가해 STATIC 페이지가 요구하는 최저·평균·시작 HR과
    ///   추이 그래프를 실제 데이터로 채운 뒤 켰다.
    ///   ⚠️ 실수중 검증은 아직 수행하지 않았다 — 출시 전 FREEDIVE_FIELD_TEST.md의 항목을 반드시 거칠 것.
    static let freediveEnabled = true

    // MARK: - 서브잠수 진입/종료 (수심 종목)

    /// 잠수 시작 판정 수심 (m) — 스쿠버(1.2m)보다 얕게: 프리다이브는 빠르게 하강
    /// ⚠️ TODO: Ultra 튜닝 — 파도(0.5~1.0m)가 잠수로 오인되지 않는 하한 확인
    static let diveStartDepth: Double = 1.0

    /// 잠수 시작 sustain (s) — 순간 파도 배제
    static let diveStartSustainSec: Int = 1

    /// 수면 복귀(=서브잠수 종료) 판정 수심 (m)
    static let surfaceDepth: Double = 0.5

    /// 수면 복귀 sustain (s) — 이 시간 지속되면 잠수 종료로 확정
    static let surfaceSustainSec: Int = 2

    /// 유효 잠수로 인정할 최소 시간 (s) — 이보다 짧으면 파도/노이즈로 보고 카운트 안 함
    /// ⚠️ TODO: Ultra 튜닝
    static let minValidDiveSec: Int = 3

    /// 유효 잠수로 인정할 최소 수심 (m)
    static let minValidDiveDepth: Double = 1.5

    // MARK: - 수면 휴식 (Surface Interval)

    /// 권장 수면휴식 = max(직전 잠수시간 × multiplier, minSurfaceInterval)
    /// (사용자 설정 FreediveSettings.surfaceIntervalMultiplier / minSurfaceInterval로 덮어씀)
    static let defaultSIMultiplier: Double = 2.0
    static let defaultMinSurfaceIntervalSec: Int = 120

    // MARK: - 정보성 빠른 상승 알림 (구 'SWB 블랙아웃 경고' — v2.0 안전 재설계)
    // ⚠️ v2.0 (P0 안전 리뷰): DAN 자료상 블랙아웃은 상승속도 하나로 감지할 수 없고, 프리다이버의
    //   정상 상승은 ~1.8 m/s에 이른다. 이전 기본값(0.5 m/s)은 사실상 모든 정상 상승에 '위험' 햅틱을
    //   울렸고(표시 밴드 녹색 상한 0.8과도 모순), '천천히 상승' 지시는 호흡정지 시간을 늘려 오히려
    //   위험할 수 있다. → ① 지시형 문구 제거(정보성 '빠른 상승 감지'로 재문구) ② 기본 비활성
    //   (FreediveSettings.enableBlackoutWarning = false) ③ 임계값을 정상 상승 위로 상향.
    //   안전 전문가 검증 없이는 게이트 ON 시에도 기본 활성으로 전환하지 말 것.

    /// 정보성 빠른 상승 알림: 상승 속도(상향, m/s)가 이 값을 초과해 지속되며 수면 근처 통과 시 1회 알림.
    /// 표시 밴드(ascentFastMin=1.3 적색)보다 확실히 위 — 정상 상승(≤1.8)에서 오발하지 않게.
    /// ⚠️ 블랙아웃을 감지/예방하지 못한다 — 순수 정보 제공. 활성화 전 안전 전문가 검증 필수.
    static let swbAscentSpeed: Double = 1.8      // m/s (상향) — v2.0: 0.5 → 1.8 (P0 재설계)
    static let swbAscentSustainSec: Int = 2
    /// 알림 평가를 적용할 상위 수심대 (m)
    static let swbDangerDepth: Double = 6.0

    // MARK: - 상승속도 표시 밴드 (수중 화면 화살표)
    // ⚠️ 임시값 — 프로덕트 오너 확정 + Ultra 실수중 튜닝 필요. 스쿠버(0.15m/s≈9m/min) 임계 재사용 금지:
    //    프리다이버는 의도적으로 더 빠르게 상승한다(레크 목표 ≈1.0 m/s).
    /// 표시 데드존 (m/s) — 이 미만 상향은 0(하강/정지)으로 보고 화살표 미표시
    static let ascentDisplayDeadzone: Double = 0.05
    /// '느림/안전' 상한 (m/s 상향): 이하이면 녹색
    static let ascentSlowMax: Double = 0.8
    /// '빠름/주의' 하한 (m/s 상향): 이상이면 적색.
    /// v1.1.7 (2026-09): 종전 주석이 `swbAscentSpeed=0.5`를 인용했으나 그 값은 v2.0 P0 재설계에서
    ///   1.8로 바뀌었다(위 선언 참조). 즉 정보성 SWB 알림(1.8)이 이 표시 밴드(1.3)보다 **위**에 있어,
    ///   화면이 적색이 되어도 알림은 아직 울리지 않는 것이 정상이다.
    static let ascentFastMin: Double = 1.3

    // MARK: - 세션 종료 (수면에서 장시간 무활동)

    /// 마지막 잠수 후 이 시간 동안 재하강이 없으면 세션 자동 종료 후보 (s)
    /// 스쿠버 180초보다 길게 — 프리다이버는 수면 휴식이 길 수 있음
    ///
    /// v1.1.7 (2026-09, 출시 감사): **600 → 1800(30분).** 10분은 실제 프리다이빙에서 일상적인
    ///   회복 시간이다 — 30~40 m CWT 뒤 회복은 보통 10~20분이고, 첫 잠수 전 라인·부이·버디 준비도
    ///   그만큼 걸린다. 그 사이 세션이 조용히 끝나면 이후 잠수가 아예 기록되지 않는데, 사용자는
    ///   계속 기록 중이라고 믿는다(자동 종료는 저장은 하지만 런처로 빠진다).
    ///   이 값은 재개 창(loadResumableSession)이기도 하므로, 긴 회복 중 크래시도 재개된다.
    ///   방치된 세션은 이 30분과 수동 타이머 상한(manualMaxDiveSec) 두 겹으로 여전히 회수된다.
    static let sessionIdleEndSec: Int = 1800
    /// v2.0.1 (감사 3라운드): 워터락 중 액션 버튼 종료의 '한 번 더' 확인 창(초).
    ///   젖은 손으로 물리 버튼을 두 번 누르기에 충분하고, 무응답이면 조용히 만료된다 —
    ///   무응답으로 세션이 끝나지 않는다는 계약은 그대로다.
    static let endConfirmWindowSec: TimeInterval = 8.0

    /// P1 안전망 — v1.2 (2026-06 audit V8): 잠수 중(.diving) 깊이 센서가 이 시간 이상 끊기고
    /// last-known 수심이 surfaceDepth 미만(수면 추정)이면 현재 잠수를 마감하고 세션 종료를 emit한다.
    /// last-known 수심이 깊으면(다이버가 아직 수중일 수 있음) 이 시간엔 종료하지 않고
    /// sensorLostAbsoluteEndSec까지 세션 유지 — 스쿠버 DiveStateEngine absolute-timeout P1 수정 미러.
    /// 일반 프리다이브(수초~수분)보다 충분히 길게 잡아 센서 blip 오발 방지. ⚠️ TODO: Ultra 튜닝.
    static let sensorLostEndSec: Int = 60

    /// v1.2 (2026-06 audit V8): 센서 끊김 절대 상한 — last-known 수심이 깊게 고착돼도 이 시간을 넘으면
    /// 수심 무관 강제 종료. 프리다이브는 감압 의무가 없고 어떤 실제 잠수도 수분을 넘지 않으므로
    /// (CWT 세계기록 ~4.5분, STA 인간 한계 ~12분 — manualMaxDiveSec와 동일 근거) 이 시간 연속 끊김
    /// 후에도 잠수가 계속될 수 없다 → 죽은 센서가 세션/워크아웃/Extended Runtime을 영영 가두는 것 방지.
    static let sensorLostAbsoluteEndSec: Int = manualMaxDiveSec   // 1200s = 20분

    /// STA/DYN 수동 타이머 안전 상한 (s) — 실행 중 타이머를 잊거나 워치를 벗어 phase가 .diving으로
    /// 무한 유지되면 Extended Runtime/workout이 계속 살아있는다. 어떤 실제 시도보다 충분히 길게(STA 인간
    /// 한계 ~12분, 기본 목표 180s) 잡아 정당한 시도는 방해 않고, 초과 시 강제 마감(불완전)+세션 종료.
    static let manualMaxDiveSec: Int = 1200   // 20분

    /// v2.0 (P0 후속): 재개 직후 '진행 중이던 잠수' 판정 대기 상한 (s) — 크래시/재부팅 재실행 후
    /// 신선한 수심·출수 증거가 이 시간 안에 오지 않으면 마지막 관측 시각으로 정직 마감한다
    /// (이중 계수·무한 대기 방지 — 이후 실제 하강은 새 잠수로 정상 감지).
    static let interruptedDiveDecisionTimeoutSec: Int = 60

    // MARK: - 정적(STA) / 다이나믹(DYN) — 타이머 기반 (수심 센서 미사용)

    /// STA/DYN은 수심이 아니라 사용자 탭(시작/정지) 또는 워크아웃으로 구동.
    /// 거리 추정(DYN)은 모션 기반 — Phase 2에서 구현 예정.
}
