//
//  DiveThresholds.swift
//  DiveComputer
//
//  모든 수심/시간 임계값의 단일 진실 공급원 (Single Source of Truth)
//  DiveStateEngine, DiveSessionController, AlarmEngine, DepthFusionPipeline,
//  PresentationThrottle 등 모든 컴포넌트가 이 값을 참조
//
//  v2.2: 실기기 노이즈 허용 기반 상용 세팅
//  수면 0~0.5m 진동, velocity 불안정, 워터락 해제 실패 등
//  실제 Apple Watch Ultra 환경에서 검증된 임계값

import Foundation

#if os(watchOS)

/// 다이빙 컴퓨터의 모든 수심·시간·속도 임계값
/// 하드코딩된 매직넘버를 제거하고, 변경 시 한 곳만 수정하면 전체 반영
///
/// v2.2: 실기기 안정화 세트 — 이론 최적값이 아닌 노이즈 허용 기반
enum DiveThresholds {

    // MARK: - Dive Entry (surface/armed → diving)
    //
    // v2.5: 다이빙 시작 기록 조건 강화
    //   - 1.4 → 1.2m: 실제 입수 감지 + velocity 확인으로 오진입 방지
    //   - velocity 0.08 → 0.1: 수면 튐(velocity 없음) 필터링 강화
    //   - 리셋 1.0 → 0.8m: 데드밴드 0.8~1.2m과 동기화
    //   - 센서 안정화 3초: 진입 직후 스파이크/알람 차단

    /// 다이빙 진입 판정 수심 (m) — 이 수심 초과 시 진입 카운터 증가
    static let diveEntryDepth: Double = 1.2

    /// 다이빙 진입 리셋 수심 (m) — 이 수심 미만이면 진입 카운터 리셋
    static let diveEntryResetDepth: Double = 0.8

    /// 다이빙 진입 지속 시간 (초) — 연속 이 시간 이상 유지해야 진입
    static let diveEntrySustainSec: Int = 3

    /// 다이빙 진입 최소 하강 속도 (m/s) — 양수 = 하강
    /// v4.0.8 (audit fix St1): 0.1 → 0.15.
    ///   사유: 1–2m 너울에서 평균 속도 ≈ 0.12 m/s → 의도 없는 다이빙 false-trigger 가능.
    ///   실제 다이빙 하강은 0.3–0.5 m/s 이상이라 0.15는 정상 다이빙엔 영향 없음.
    static let diveEntryMinVelocity: Double = 0.15

    /// 센서 안정화 보호 구간 (초) — 다이빙 진입 후 이 시간 동안 스파이크/알람 차단
    static let sensorStabilizationSec: Int = 3

    // MARK: - Surface Confirm (diving → surfacing)
    //
    // v2.2: 0.3 → 0.6m — 실기기 수면 튐(0~0.5m) 흡수
    //        5s → 6s, velocity 0.05 → 0.08 — 실기기 노이즈 허용

    /// 수면 확인 판정 수심 (m) — 이 수심 미만 시 수면 카운터 증가
    static let surfaceConfirmDepth: Double = 0.6

    /// 수면 확인 지속 시간 (초) — 연속 이 시간 이상 유지해야 수면 확인
    static let surfaceConfirmSec: Int = 6

    /// 수면 확인 최대 속도 (m/s) — 이 속도 미만이어야 수면으로 판정
    static let surfaceConfirmMaxVelocity: Double = 0.08

    // MARK: - Emergency Surface Fallback
    //
    // v2.2: 10s → 8s — velocity 불안정으로 정상 경로 실패 시 더 빠른 폴백

    /// 비상 수면 판정 시간 (초) — 속도 무관, 수심 < surfaceConfirmDepth 지속 시 강제 수면
    /// 다이빙 **끝**의 수면 확정 경로다 — velocity 노이즈로 정상 경로(§1)가 실패했을 때의 폴백.
    /// v2.0.1: 입수 전이라고 다른 임계를 쓰지 않는다(그 분기는 도달 불가라 삭제 — DiveStateEngine §2 주석).
    ///   갑판 유예는 .surfacing의 surfaceAutoEndSec가 담당한다(preEntryAbortSec 주석 참조).
    static let emergencySurfaceSec: Int = 8

    /// 입수 전 유예 **요구치** (초) — 다이브를 시작했지만 한 번도 입수하지 않은 채 수면에 머물 수 있어야 하는 최소 시간.
    ///
    /// v2.0 (2026-09, 오너 요청 8s → 180s): 실제 순서는 '배 위에서 액션 버튼 → 버디 체크·신호 →
    ///   자이언트 스트라이드'라 8초는 빠듯했다. 넘기면 다이브가 조용히 끝나 다시 무장해야 했다.
    ///
    /// v2.0.1 (2026-09 감사): 이 값은 **요구치**이지 어떤 코드가 세는 카운터가 아니다.
    ///   v2.0이 DiveStateEngine.tickDiving에 넣었던 '입수 전 중단' 분기는 도달 불가였고(그 파일의 §2 주석 참조)
    ///   삭제했다. 실제로 이 유예를 제공하는 것은 .surfacing의 surfaceAutoEndSec(300초)이며
    ///   — 갑판 수동 시작은 6초 뒤 .surfacing이 되고 305틱에 종료된다 —
    ///   PreEntryAbortWindowTests가 엔진을 직접 돌려 '180초를 넘긴다'를 고정한다.
    ///   이 상수를 다시 엔진 카운터로 쓰려는 시도는 §2 주석의 안전 논거를 먼저 읽을 것.
    static let preEntryAbortSec: Int = 180

    // MARK: - Auto-end (surfacing → postDive)

    /// 수면 자동 종료 시간 (초) — surfacing 상태에서 depth < surfaceAutoEndDepth 지속 후 postDive 전환
    /// v1.1.5 (2026-07, 풀테스트 피드백): 180→300초. 얕은 물에서 자주 수면에 오르는 반복 다이빙 시
    ///   조기 자동종료 방지. 감압/안전정지 의무 중엔 종료 프롬프트가 별도로 차단되므로 안전.
    static let surfaceAutoEndSec: Int = 300

    /// 수면 자동 종료 수심 (m) — surfacing 상태에서 이 수심 미만이면 자동 종료 카운터 증가
    /// v2.9: 기존 1.0m → 2.0m — 센서 잔류값(1.4m 등)으로 종료 불가 버그 방지
    /// v3.1: 2.0m → 1.0m — 사용자 요청, 얕은 수심 기준 복원
    ///       (센서 잔류값 문제는 stuckShallowSurfacingTimeoutSec 90초 + near-zero threshold 0.8m 캡으로 방어)
    static let surfaceAutoEndDepth: Double = 1.0

    /// 센서 고착 강제 종료 시간 (초) — diving에서 depth<5m + |v|<게이트 지속 시 강제 postDive
    /// 실 하드웨어에서 HK 센서가 잔류 수심을 지속 보고하는 경우 대응(워터락 감금 방지 페일세이프)
    /// v1.1.5 (2026-07, 외부 리뷰): 90 → 150. 얕은 곳(3~5m)에 정지해 있는 '진짜 다이버'(풀 강습 강사,
    ///   호버링 촬영)도 이 조건을 충족할 수 있는데, 기존 90s는 UI 확인창(카운터 60s 트리거 + 60s 카운트다운
    ///   = 120s)보다 먼저 발화해 어떤 가시적 경고도 없이 다이브를 강제 종료했다. 150s = 트리거 60s +
    ///   확인창 60s + 여유 30s. UI 트리거가 엔진 카운터(≥60)만을 조건으로 쓰므로(순간 속도 조건 제거 —
    ///   DiveMainView stuckShallowDiving 참조) 강제 종료 전에 항상 60초 카운트다운이 먼저 표시된다.
    ///   진짜 필터 고착 시 탈출이 90→150s로 늦어지는 대가는 수용(탈출 보장 자체는 유지).
    ///   ⚠️ diving 경로 전용 — surfacing의 1.0~2.2m 잔류값 고착은 UI 창이 없는 경로라 아래 별도 상수(90s 유지).
    static let stuckShallowTimeoutSec: Int = 150

    /// v1.1.5 (2026-07): surfacing phase의 센서 잔류값 고착(1.0~2.2m) 강제 종료 시간 (초).
    ///   이 경로는 다이버가 이미 물 밖(출수 후 잔류값)일 가능성이 높고 UI 확인창이 없으므로
    ///   (surfacingSeconds는 depth<1.0m에서만 누적 → 이 밴드에선 확인창 트리거 불가),
    ///   diving 경로의 150s 상향에 동반 지연시키지 않고 원래 지연(90s)을 유지한다.
    static let stuckShallowSurfacingTimeoutSec: Int = 90

    /// v3.3: postDive 정착 시간 (초) — 이 시간 동안 수면 유지 시 idle로 자동 전환
    /// 2회차 다이빙 가능하도록 함 (기존 버그: postDive에 영구 고착)
    /// 60초 = 사용자가 탱크 교체/휴식 후 재다이빙 준비 기본 시간
    static let postDiveToIdleSec: Int = 60

    /// v4.0.1 (Apr 28): postDive 절대 타임아웃 (초) — depth 무관 강제 idle 복귀
    /// audit 결과 발견된 버그: postDiveSettlingCounter는 depth<0.6m 조건에서만 증가.
    /// watch에 물기/이슬이 남아 sensor가 0.7~1.1m로 오인하면 영원히 카운터 리셋 → postDive 영구 고착.
    /// 5분 = 다이빙 인터벌 최소 보장 시간 + 센서 자가 회복 시간 충분.
    static let postDiveAbsoluteTimeoutSec: Int = 300

    // MARK: - Dead Band (상태 전이 억제 구간)
    //
    // v2.5: 0.8~1.2m — diveEntryDepth/ResetDepth와 동기화
    //   - 0.8m 미만: 확실한 수면 → 카운터 리셋
    //   - 0.8~1.2m: 데드밴드 → 카운터 동결 (증가도 리셋도 안 함)
    //   - 1.2m 초과: 확실한 수중 → 진입 카운터 증가
    //
    // ⚠️ v1.1.7 (2026-09 감사): 아래 두 상수는 **어디에서도 참조되지 않는다**(호출부 0).
    //   DiveStateEngine이 실제로 쓰는 값은 Params(DiveStateEngine.swift:210,214)의
    //   entryDepth = diveEntryDepth(1.2m) / surfaceDepth = surfaceConfirmDepth(0.6m)이며,
    //   수면 판정 하한은 0.8m가 아니라 0.6m다. 위 v2.5 서술은 현재 FSM과 일치하지 않는다.
    //   상수를 지우지 않고 남기는 이유는 CLAUDE.md의 '버전태그 주석은 갱신한다' 규약에 따라
    //   과거 판정 이력을 보존하기 위함이다 — 새 코드에서 이 값을 참조하지 말 것.

    /// (미사용) 과거 데드밴드 하한 (m) — 실제 FSM은 surfaceConfirmDepth(0.6m)를 쓴다.
    static let deadBandLow: Double = 0.8

    /// (미사용) 과거 데드밴드 상한 (m) — 실제 FSM은 diveEntryDepth(1.2m)를 쓴다.
    static let deadBandHigh: Double = 1.2

    // MARK: - Depth Display (UI)
    //
    // v3.0: zeroSnap 0.6 → 0.05 — 애플 기본 수심앱처럼 0.1m 정밀도 표시
    //        Kalman+EMA 파이프라인이 노이즈 충분히 필터링하므로
    //        0.05m(5cm) 미만만 0으로 스냅

    /// UI 수심 0 스냅 (m) — 이 수심 미만이면 표시 수심 0.0
    static let uiZeroSnapDepth: Double = 0.05

    /// UI 데드밴드 변화량 (m) — 변화량 이 미만이면 UI 업데이트 억제
    /// v2.6: 0.15→0.1 — 0.1m 해상도 표시와 일치
    /// v3.0: 0.1→0.05 — Apple Depth 앱 수준 미세 변화(5cm) 즉시 반영
    static let uiDeadbandChange: Double = 0.05

    // MARK: - Waterlock Release
    //
    // v2.2: 0.3 → 0.6m — surfaceConfirmDepth와 일치시켜
    //        수면 인식과 워터락 해제 조건 동기화

    /// 워터락 해제 안전 수심 (m) — 이 수심 미만이어야 해제 허용
    static let waterlockReleaseDepth: Double = 0.6

    /// 워터락 해제 안전 지속 시간 (초) — 연속 이 시간 이상 안전해야 해제
    static let waterlockReleaseSustainSec: Int = 3

    // MARK: - Safety Stop (AlarmEngine 참조)

    /// 안전정지 필요 최소 다이빙 수심 (m) — 최대 수심이 이 이상이어야 안전정지 활성화
    static let safetyStopMinDiveDepth: Double = 10.0

    /// 안전정지 진입 수심 (m) — 상승 중 이 수심 도달 시 안전정지 시작
    static let safetyStopEntryDepth: Double = 6.0

    /// 안전정지 유효 수심 범위 (m) — 이 범위 내에서만 카운트다운 진행
    static let safetyStopDepthRange: ClosedRange<Double> = 3.0...6.0
    /// 안전정지의 **표시** 수심(m) — 화면의 'STOP AT 5m', 복귀 배너의 'RETURN TO 5M'. 판정은 위 범위(3~6 m)가 한다.
    /// v2.1: 복귀 배너가 "5M"를 문자열에 박아 두고 있어 피트 사용자에게도 5M로 나갔다 — 값은 여기서, 단위는 설정에서 온다.
    static let safetyStopNominalDepth: Double = 5.0

    /// 안전정지 재하강 리셋 깊이 (m) — 이 수심 초과 시 완료된 안전정지 리셋
    /// v2.9: 2.0m → 6.0m — 파도/부력 조절에 의한 오작동 방지 (safetyStopEntryDepth과 동기화)
    static let safetyStopReDescentReset: Double = 6.0

    // MARK: - Deco Stop Zone (감압 정지와 안전정지가 만나는 경계)

    // 감압 정지 격자의 가장 얕은 정지 수심(m). DecoEngine의 스케줄이 끝나는 수심과 같아야 한다 —
    // 다르면 감압 정지에서 이어지는 안전정지가 엉뚱한 수심을 정지 수심으로 말한다.
    static let decoShallowestStopDepth: Double = 3.0

    // 감압 정지 수심 ± 이 값(m) 안에 있으면 '정지 수심에 있다'고 본다. 감압 정지 카운트다운과
    // 감압 정지에서 이어지는 안전정지의 유효 구간이 같은 값을 써야 한 자리에서 두 판정이 갈리지 않는다.
    static let decoStopZoneHalfWidth: Double = 1.5

    // 가장 얕은 감압 정지를 '정지 중'으로 치는 가장 얕은 수심(m).
    static var shallowestDecoStopZoneFloor: Double { decoShallowestStopDepth - decoStopZoneHalfWidth }

    // 가장 얕은 감압 정지를 '정지 중'으로 치는 가장 깊은 수심(m).
    static var shallowestDecoStopZoneTop: Double { decoShallowestStopDepth + decoStopZoneHalfWidth }

    // 감압 의무가 풀린 뒤의 안전정지를 '감압 정지에서 이어지는 정지'(표시 3 m, 구간 하한 1.5 m)로 보려면
    // 가장 얕은 감압 정지 구간에서 인정받은 초가 이 값(초) 이상이어야 한다 — 지나가며 얻은 몇 초로는 정지가 아니다.
    static let safetyStopContinuesFromDecoMinSec: Int = 30

    // 감압 의무 중 얕은 구간(안전정지 진입 수심 이하)에서 보낸 시간이 이 값(초) 이상이면
    // 감압 정지가 안전정지를 대신한다 — SafetyStopAfterDecoPolicy.subsumedByDeco 에서만 쓴다.
    static let safetyStopDecoSubsumeSec: Int = 60

    // MARK: - Re-descent (surfacing → diving)
    //
    // v2.5: diveEntryDepth와 동기화 (1.2m)

    /// 재하강 판정 수심 (m) — surfacing 중 이 수심 초과 시 다시 diving
    static let reDescentDepth: Double = 1.2

    /// 스쿠버 재하강 판정 지속 시간 (초)
    static let reDescentSustainSec: Int = 2

    /// 스쿠버 surfacing 최소 유지 시간 (초, waterlock release safe 판정용)
    static let surfacingMinHoldSec: Int = 2

    // MARK: - Scuba Ready / End Confirm

    /// 스쿠버 ready auto-start 지속 시간 (초)
    static let scubaReadySustainSec: Int = 10

    /// 스쿠버 ready timeout (초)
    static let scubaReadyTimeoutSec: Int = 300

    /// 스쿠버 surfacing 상태에서 종료 확인 프롬프트 표시 시작 시간 (초)
    /// v1.1.5 (2026-07, 풀테스트 피드백): 90→180초. 수면 도달 직후 종료 카운트다운이 너무 빨리 뜨던 문제.
    ///   프롬프트(180초) + 60초 카운트다운 = 수면 240초에 사용자 종료, 하드 자동종료는 surfaceAutoEndSec(300초).
    static let scubaEndConfirmSurfacingSec: Int = 180

    // MARK: - Baseline Reset
    //
    // v2.2: 0.3 → 0.6m, 5s → 6s — surfaceConfirmDepth와 동기화

    /// 기압 베이스라인 리셋 수심 (m) — 수면 감지 기준
    static let baselineResetDepth: Double = 0.6

    /// 기압 베이스라인 리셋 유지 시간 (초) — 수면 유지 확인
    static let baselineResetHoldSec: Double = 6.0

    // MARK: - Sensor

    /// 센서 유실 자동 종료 시간 (초) — 센서 데이터 없음 + 수심 near-zero 시 빠른 종료
    static let sensorLossAutoEndSec: Int = 15

    /// 센서 유실 절대 타임아웃 (초) — 수심 무관, 센서 유실만으로 강제 종료
    /// v2.8: Fix 1(stale depth hold)로 수심이 고정되어도 이 타임아웃으로 다이빙 종료 보장
    /// 60초 = HK 워치독 6회 재시도 후에도 복구 안 되면 종료
    static let sensorLossAbsoluteTimeoutSec: Int = 60

    /// 이번 다이브에 수심을 잃은 누적 시간(초)이 이만큼에 닿으면 NDL·TTS를 다이브 끝까지 '--'로 그린다 (오너 결정 2026-10-09 "'--'로 표시").
    /// 수심이 멈춘 동안 조직은 멈춘 수심으로 적산돼(실제 수심 미상) 복귀 뒤 표시 NDL이 실제보다 길다 — 오너가 조정할 수 있는 값이다.
    static let depthLossInvalidatesDecoAfterSec: Double = 60

    /// 수심 상실 한 번(이어진 SENSOR LOST 구간)이 누적에 들어가려면 이만큼 이어져야 한다 — 그러면 그 구간 전체가 센다.
    /// 20~45 s 주기로 흐르는 느린 HealthKit 스트림이 배달 사이의 5~15 s 조각을 쌓아 래치를 세우지 않게 한다(수심은 계속 흐르고 있다).
    static let depthLossEpisodeMinSec: Double = 30

    /// 스파이크 감지 최대 변화량 (m/s) — 1초 동안 이 이상 변하면 스파이크
    static let spikeMaxDelta: Double = 3.0

    /// v1.2 (2026-06 P0/P1): HK 수심 샘플 최대 허용 나이 (초).
    /// HKAnchoredObjectQuery(predicate:nil, anchor:nil)는 전체 이력을 반환하므로
    /// sorted.last가 "역대 최신" = 이전 다이빙 샘플일 수 있음. endDate가 이 임계 초과면
    /// 현재 다이빙 데이터가 아닌 stale(이전 다이빙/신규 미수신)로 판단해 거부한다.
    /// 20s = HK 배치 딜레이(수 초)는 허용하되 이전 다이빙 샘플(분~시간 단위)은 확실히 배제.
    /// 거부 시 rawDepth/freshness 타임스탬프를 갱신하지 않아 센서 유실이 정상 검출되고
    /// (거짓 Ready 진입·stale 수심 표시 방지), gap 처리로 NDL/deco는 보수적으로 유지됨.
    static let hkDepthMaxSampleAge: TimeInterval = 20.0
    /// v2.0.1 (감사 3라운드): 센서 상실 hold의 N₂ 보상 구간 절대 상한. 종전 86400 s(24 h)는 사실상
    ///   상한이 없는 것과 같았다 — 갑판에 몇 시간 방치된 hold가 통째로 30 m 로딩이 되어, 하지도 않은
    ///   감압 의무·DECO VIOL·24 h 비행금지를 만들어낸다. 단일 탱크 레크리에이션 다이브의 남은 저면
    ///   시간을 넉넉히 덮는 3 h로 묶는다(물 밖 증거가 잡히면 그보다 먼저 멈춘다).
    static let sensorLostHoldMaxCompensationSec: Int = 10800
    /// v2.0.2 (오너 결정 2026-09-18, 감사 4라운드): CM 증거가 **하나도 없는** hold의 보상 구간 상한(초).
    ///   위 절대 상한과는 **다른 축**이다. 절대 상한은 '증거가 있어도 이 이상은 적재하지 않는다'이고,
    ///   이 값은 'CM이 아무 말도 하지 않을 때 hold 시작으로부터 얼마까지 수중 추정을 믿어 줄 것인가'다.
    ///   CM이 함께 죽거나(Motion & Fitness 거부·CM 미탑재 포함) 침묵하면 '아직 수중'과 '갑판 방치'가
    ///   구분되지 않는다. 침묵을 계속 수중으로 읽으면 하지도 않은 감압 의무 → surfacedWithDecoObligation
    ///   래치 → DECO VIOL → 24 h 비행금지가 만들어진다.
    ///   **CM이 잠김 상태를 능동 보고하는 동안에는 이 값이 상한이 아니다**(SensorLostHoldWindow.boundedEnd) —
    ///   얕은 수심 엔타이틀먼트라 30 m에서는 수심이 HK에서 오고 CM은 계속 측정을 보내므로,
    ///   'HK 사망 + CM 생존'이 hold의 정상적인 모습이다. 그 경우까지 15분에서 자르면 정상적인 긴
    ///   다이브의 로딩을 잘라낸다(비보수).
    static let sensorLostHoldNoEvidenceMaxSec: Int = 900

    // MARK: - Depth Sensor Hardware Limit (40m)
    //
    // v1.2 (2026-06 실사용 잔여): Apple Watch Ultra 수심계 작동 범위는 0~40m(EN13319).
    // 40m 초과 시 보고 수심이 ~40m에 동결된 채 계속 수신될 수 있어(센서 유실 아님 —
    // 샘플이 계속 오므로 freshness/sensor-loss 경로와 무관) deco가 실제보다 얕은 수심으로
    // 계산되는 비보수 위험이 있음.
    // ⚠️ CMWaterSubmersionManager.submersionState(.approachingMaxDepth/.pastMaxDepth)와
    //   maximumDepth는 이 신호로 쓸 수 없음: 본 앱은 shallow-depth 엔타이틀먼트라
    //   maximumDepth≈6m → 모든 일반 다이빙의 ~5.4m/6m 통과 시 발화(허위 경보).
    //   40m 한계는 융합 수심(bypassSnapDepth/calcDepth) 임계값으로 검출한다.

    /// 수심계(하드웨어) 공칭 한계 (m) — 알람 칩 등 표시용 단일 소스. 판정은 아래 Warn/CapZone 임계가 담당.
    /// v1.1.7 (2차 감사): 칩 문자열의 하드코딩 "40M"을 제거하고 사용자 단위로 변환해 표시하기 위해 추출.
    static let sensorMaxDepthNominal: Double = 40.0

    /// 수심계 한계 접근 경고 임계 (m) — DEPTH_LIMIT warning 알람 트리거
    static let sensorMaxDepthWarn: Double = 38.0

    /// 수심계 한계 접근 경고 해제 임계 (m) — 히스테리시스
    static let sensorMaxDepthWarnClear: Double = 37.0

    /// 수심계 한계 동결 구간 진입 임계 (m) — 이 수심 이상이면 센서가 40m 캡에
    /// 도달했을 수 있음 → DEPTH_LIMIT critical 알람 + deco 조직 로딩 입력 보수 마진
    static let sensorMaxDepthCapZone: Double = 39.5

    /// 수심계 한계 동결 구간 해제 임계 (m) — 히스테리시스
    static let sensorMaxDepthCapZoneClear: Double = 38.5

    /// 동결 구간 deco 조직 로딩 보수 베이스 마진 (m) — 캡 구간 진입 즉시 적용되는 최소 마진.
    /// v1.2 (2026-06 out-of-range 40m): 체류 시간 램프(과거 65m까지 가산) 제거. 이 마진은 이제
    ///   고정 측정-경계 캡(loadDepth = 한계 + 마진 ≈ 43m)의 유일한 가산항이다.
    /// 표시 수심·maxDepth·로그에는 절대 미적용 — 실측만 기록.
    static let sensorMaxDepthLoadMargin: Double = 3.0

    /// v1.2 (2026-06 out-of-range 40m): 수심계 하드웨어 측정 상한 (m) — Ultra 수심계 EN13319 작동 범위 상한,
    ///   동시에 앱의 인증 운용 상한(Apple 3rd-party Ultra 다이브앱 ≤40m). 캡 구간 고정 로딩 수심의 기준점
    ///   (loadDepth = 한계 + 마진 ≈ 43m). >40m 실수심은 앱 인증 범위 밖이며, deco 추정 대신 DEPTH_LIMIT
    ///   critical 알람으로 '즉시 상승'을 신호한다(시간-램프로 65m까지 추정하던 과거 동작 폐기).
    static let sensorMaxDepthHardLimit: Double = 40.0

    // MARK: - UI Presentation Stabilization

    /// Phase 표시 최소 유지 시간 (초) — 경계 조건에서 깜빡임 방지
    static let phaseMinHoldSec: Double = 1.5

    /// NDL 표시 최소 유지 시간 (초) — 변경 후 이 시간 동안 다시 변경 안 함
    static let ndlMinHoldSec: Double = 3.0

    /// NDL 표시 스냅 단위 (분) — v3.0: 5분→1분 정밀 표시
    static let ndlSnapInterval: Int = 1

    /// NDL 색상 경보 임계 (분) — v1.1.5 (2026-07): 클래식/V5 두 레이아웃의 NDL 색 기준 단일화.
    ///   이전에는 클래식 20/10, V5 10/5로 갈려, 같은 NDL(예: 15분)이 레이아웃에 따라 경고(주황)/안전(초록)으로
    ///   달리 표시됐다(사용자가 iPhone에서 자유 전환 가능). 더 보수적(더 이른 경고)인 20/10으로 통일 —
    ///   어떤 사용자도 기존보다 '덜' 경고받지 않는 안전 방향. 표시 색상만 관장하며 deco 계산/알람과 무관.
    ///   ndl ≤ danger → 빨강, ≤ warn → 주황, 그 외 초록.
    static let ndlColorWarnMinutes: Int = 20
    static let ndlColorDangerMinutes: Int = 10

    /// 상승속도 색상 경보 임계 (m/min) — v1.1.5 (2026-07): 클래식/V5 상승속도 숫자색 기준 단일화.
    ///   AlarmEngine 밴드(CAUTION ≥9, WARNING ≥12)와 일치 — 화면 색이 실제 알람 심각도와 같은 위험도를
    ///   말하도록. 이전 클래식은 이진(>9 즉시 빨강)이라 caution 수준을 최고 위험처럼 표시(cry-wolf).
    ///   |rate| > critical → 빨강, > warn → 주황, 그 외 정상색. 표시 색상만 관장(알람/햅틱과 무관).
    static let ascentColorWarnMpm: Double = 9.0
    static let ascentColorCriticalMpm: Double = 12.0

    /// v1.1.7 (2026-09 구조 정리): 상승속도 알람 밴드 — AlarmEngine이 9.0/12.0/15.0을 각각
    ///   하드코딩하고 있어, 위 색상 임계와 이중 소스였다(색은 12에서 빨강, 알람은 15에서 CRITICAL).
    ///   두 값이 같은 의미인 CAUTION/WARNING은 위 상수를 그대로 재사용하고, CRITICAL만 별도로 둔다.
    ///   임계를 조정할 때 한 곳만 고치면 되도록 이름으로 관계를 드러낸다.
    static let ascentAlarmCautionMpm: Double = ascentColorWarnMpm       // 9.0
    static let ascentAlarmWarningMpm: Double = ascentColorCriticalMpm   // 12.0
    /// CRITICAL은 색상 체계에 대응 항목이 없다(색은 12 이상이면 모두 빨강).
    static let ascentAlarmCriticalMpm: Double = 15.0
    /// CRITICAL 해제 히스테리시스 (2.5m 마진)
    static let ascentAlarmCriticalClearMpm: Double = 12.5

    /// Ceiling 표시 데드밴드 (m) — 이 미만 변화는 UI에 반영 안 함
    static let ceilingDeadbandChange: Double = 0.3

    /// 상승속도 표시 EMA alpha — 표시값 추가 스무딩
    static let ascentRateDisplayEMA: Double = 0.3

    /// 상승속도 표시 데드밴드 (m/min) — 이 미만 변화는 UI에 반영 안 함
    static let ascentRateDeadbandChange: Double = 0.5

    /// 안전정지 시간 표시 최소 변화 (초) — 이 미만 변화는 UI에 반영 안 함
    static let safetyStopDisplayDeadband: Int = 1

    // MARK: - Alarm Depth Guard
    //
    // v2.2: 0~1m 구간에서 알람 완전 차단

    /// 알람 발동 최소 수심 (m) — 이 수심 미만에서는 알람 평가 중단
    static let alarmMinDepth: Double = 1.0

    // MARK: - No-Fly Eligibility
    //
    // v1.2 (2026-06 실사용 점검): 1.2m 자동 진입으로 기록된 스노클링 덕다이브 세션이
    // NoFlyEngine 최소 12h(48h 내 이력 있으면 18h — v1.1.7 DAN 티어) 베이스에 걸려
    // 실다이빙의 비행금지를 과도하게 연장하는 오정보 방지

    /// 비행금지 계산 대상 최소 최대수심 (m) — 이 수심 미만 + 무감압 다이빙은
    /// no-fly 계산과 반복 이력(48h 윈도우)에서 제외.
    /// 3m 미만 무감압은 N2 부하 무시 가능(DAN 비행금지 가이드 적용 대상 아님).
    /// 기존 noFlyUntil은 그대로 유지되므로 실다이빙의 감압 보수성은 비훼손.
    static let noFlyMinEligibleDepth: Double = 3.0

    /// v1.1.4 (2026-07, 안전 리뷰 P3): 얕은 세션 no-fly 제외 게이트를 단일 순수 함수로 추출 —
    ///   endDive 파이프라인의 인라인 조건과 회귀 테스트가 같은 진실 소스를 쓰도록 한다.
    ///   대상 조건: 최대수심 >= 3m '또는' 감압 의무. 즉 3m 미만이라도 deco면 반드시 계산 대상(보수).
    static func isNoFlyEligible(maxDepth: Double, decoRequired: Bool) -> Bool {
        return maxDepth >= noFlyMinEligibleDepth || decoRequired
    }

    /// v1.1.7 (감사 P2): 복구 finalize 전용 판정 — 크래시 복구 세션은 영속된 마지막 수심(입수 시드 1.2m 등)만
    ///   남아 실제 최대수심을 모른다. 수심 대신 '지속시간 10분 이상 또는 감압 이력'으로 no-fly 대상 판정.
    ///   (정상 종료 스노클 세션에는 적용하지 않음 — 게이트 원래 목적 보존.)
    static let recoveredRecordMinDuration: TimeInterval = 10 * 60
    static func isNoFlyEligibleRecoveredRecord(duration: TimeInterval, decoRequired: Bool) -> Bool {
        return decoRequired || duration >= recoveredRecordMinDuration
    }
}

#endif
