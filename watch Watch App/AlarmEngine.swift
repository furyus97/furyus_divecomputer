//
//  AlarmEngine.swift
//  DiveComputer
//
//  Safety alarm engine for dive computer.
//  Evaluates depth, ascent rate, NDL, ceiling, sensor status
//  and produces active alarms with hysteresis, sustain, and cooldown.
//
//  WARNING: This is a recreational tool — NOT a certified dive computer.
//

import Foundation

// MARK: - Alarm Enums

enum AlarmLevel: Int, Comparable, CaseIterable {
    case info = 0
    case caution = 1
    case warning = 2
    case critical = 3

    static func < (lhs: AlarmLevel, rhs: AlarmLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

enum AlarmType: String, CaseIterable {
    case ascentRate = "ASCENT_RATE"
    case ndl = "NDL"
    case deco = "DECO"
    case ppo2 = "PPO2"
    case safetyStop = "SAFETY_STOP"
    case sensor = "SENSOR"
    /// v1.2 (2026-06 실사용 잔여): 수심계 40m 하드웨어 한계 접근/도달 — DiveThresholds
    /// "Depth Sensor Hardware Limit" 참고 (CM .pastMaxDepth는 shallow 엔타이틀먼트라 사용 불가)
    case depthLimit = "DEPTH_LIMIT"
    /// v2.2 (lane B): 산소 노출 누적(CNS%) — OxygenToxicity(NOAA 1회 노출 한계). 80 % 주의(caution) · 100 % 치명.
    ///   80 %는 **DiveCore의 보수적 사전 경고 임계**다 — 산소 독성이 생기는 생리학적 경계가 아니다(오너 결정 2026-09-27 §3).
    case cns = "CNS"
}

// MARK: - Haptic Event

enum HapticPattern: Equatable {
    case single          // 단일 햅틱
    case double          // 이중 햅틱
    case repeated        // 반복 햅틱 (CRITICAL용)
    case strong          // 강한 단발 (안전정지 완료 등)
    /// v2.2 (lane B 리뷰): 치명 햅틱(.failure 3연타)을 **3초 반복 없이** — 규칙이 다이브 끝까지 풀리지 않는 치명(CNS 100 %)용.
    ///   재생은 `.repeated`와 같은 버스트라 80 %의 `.double`(.notification 2회)과 손목에서 구분된다. 3초 반복 블록은
    ///   `rule.hapticPattern == .repeated`에만 걸린다.
    ///   v2.2 (cns 레인, 오너 결정 2026-09-27 §3): '한 번'이 아니라 **최초 진입 즉시 + 100 % 이상인 동안 5분마다**다.
    ///   그 주기는 규칙의 `reAlertIntervalSeconds`가 정하고(AlarmEngine.appendReAlertHapticsIfDue), 매 샘플 진동은 없다.
    case criticalOnce
}

struct HapticEvent: Equatable {
    let alarmType: AlarmType
    let level: AlarmLevel
    let pattern: HapticPattern

    static func == (lhs: HapticEvent, rhs: HapticEvent) -> Bool {
        lhs.alarmType == rhs.alarmType &&
        lhs.level == rhs.level &&
        lhs.pattern == rhs.pattern
    }
}

// MARK: - Active Alarm

struct ActiveAlarm: Identifiable, Equatable {
    let id: String           // AlarmType.rawValue + level suffix
    let type: AlarmType
    let level: AlarmLevel
    let message: String
    let activatedAt: Date

    static func == (lhs: ActiveAlarm, rhs: ActiveAlarm) -> Bool {
        lhs.id == rhs.id
    }
}

// MARK: - Banner State

struct AlarmBannerState: Equatable {
    let level: AlarmLevel
    let message: String
    let isFlashing: Bool     // CRITICAL일 때 깜빡임
    /// v3.3: 사용자가 인지(acknowledge)한 알람 ID — 이 ID와 같으면 flash/haptic 반복 억제
    /// 물리적 조건이 해제되면 자동으로 nil로 초기화
    let acknowledgedAlarmId: String?

    static let idle = AlarmBannerState(level: .info, message: "", isFlashing: false, acknowledgedAlarmId: nil)

    init(level: AlarmLevel, message: String, isFlashing: Bool, acknowledgedAlarmId: String? = nil) {
        self.level = level
        self.message = message
        self.isFlashing = isFlashing
        self.acknowledgedAlarmId = acknowledgedAlarmId
    }
}

// MARK: - Sensor Status

enum SensorStatus: Equatable {
    case normal
    case stale           // 데이터 오래됨 (5초+)
    case unavailable     // 센서 연결 끊김 (15초+)
}

// MARK: - Alarm Input

struct AlarmInput {
    var depth: Double = 0.0              // meters (표시 수심 — hysteresis/snap 적용, UI/안전정지/PPO2용)
    /// 계산 수심 (m) — Kalman+EMA. 다이빙 중 5초 hold 후 surface snap 가능.
    var calcDepth: Double = 0.0
    /// v4.0.8 (audit fix S1): ceiling 위반 알람 전용 — Kalman 출력 그대로, surface snap 비적용.
    /// calcDepth는 다이빙 중에도 5초 stuck 후 0으로 snap 가능하므로 ceiling 알람을 무력화함 →
    /// 센서가 일시 0m 부근으로 stuck되어도 ceiling 위반은 *실제 수심* 기준으로 비교해야 안전.
    var bypassSnapDepth: Double = 0.0
    var ascentRate: Double = 0.0         // m/min (음수 = 상승, 양수 = 하강)
    var ndl: Int = 99                    // no-deco limit (minutes)
    var ceiling: Double = 0.0            // deco ceiling (meters)
    var decoRequired: Bool = false       // 감압 필요 여부
    var currentPPO2: Double = 0.21       // 현재 수심에서의 실제 PPO₂ (bar)
    var ppO2Limit: Double = 1.40         // PPO₂ working 한계 (설정값, ppO2Dive)
    /// v4.0.8 (audit fix A3): deco 단계 PPO₂ 한계 (NOAA contingency 1.6 bar 표준).
    /// `decoRequired` 시 ppO2Limit 대신 이 값으로 warning — deco 가스(higher O2)가 정상 사용되는 단계에서
    /// 1.40 working 한계로 잘못 alarm되는 것 방지.
    var ppO2DecoLimit: Double = 1.60
    var sensorStatus: SensorStatus = .normal
    var isDiving: Bool = false
    var maxDepthReached: Double = 0.0    // 이번 다이빙 최대 수심
    var diveSeconds: Int = 0             // 다이빙 경과 시간
    var predictedNDL3min: Int = 99       // 3분 후 예측 NDL (-1=미구현, 99=무한)
    /// v2.3: DiveStateEngine phase — surfacing에서 알람 완전 차단
    var phase: DivePhaseV2 = .idle
    /// v1.1.4 (2026-07, 실사용 감사 HIGH): 사용자 설정 NDL 조기 경고 임계(분) — iPhone 알람 설정의
    /// 'Deco Time Remaining'(settings.decoTimeRemaining, 1~30, 기본 10). 예전엔 어디서도 소비되지 않는
    /// 죽은 컨트롤이었다. CAUTION NDL 룰의 상한을 max(5, 이 값)으로 확장해 배선 — 5/3/1분 사다리는
    /// 제거 불가 하한(≤5로 설정해도 오늘 동작 그대로, 절대 덜 경고하지 않음).
    var ndlEarlyWarningMinutes: Int = 10
    /// v2.2 (lane B): 현재 CNS(%) — 잔류 포함. DiveCoreEngine이 ppO₂ 알람과 **같은 ppO₂**(currentPPO2)로 적산한 값이다.
    ///   기본 0 = 추적하지 않음(알람 없음). 다이브 중에는 줄지 않으므로 규칙은 사실상 다이브 끝까지 걸려 있다.
    var cnsPercent: Double = 0
    /// v2.2 (cns 레인, 오너 결정 2026-09-27 §3): CNS 80 % **주의**의 햅틱(과 그 소리)을 낼 것인가 — 사용자 설정
    ///   (AppSettings.cnsCautionAlertEnabled, 기본 켬). 끄면 햅틱만 빠지고 규칙·칩·가스 페이지의 주황 값은 그대로다.
    ///   100 % **치명**에는 이런 입력이 없다 — 치명 시각은 끌 수 없고, 치명 햅틱은 기본 켬이며 숨기는 설정을 만들지 않는다.
    var cnsCautionAlertEnabled: Bool = true
    // 마지막 수락 수심 측정이 도착한 뒤의 시간(초, DiveSensorManager.timeSinceLastDepthDelivery).
    // SENSOR DELAY 한 에피소드가 배달 주기를 넘겼는지만 이것으로 가린다 — 통합 시계는 늦은 측정을 되감아 주기보다 길게 읽힌다.
    var depthDeliveryAge: TimeInterval = 0
}

// MARK: - Alarm Rule Configuration

private struct AlarmRule {
    let type: AlarmType
    let level: AlarmLevel
    let triggerCondition: (AlarmInput) -> Bool
    let clearCondition: (AlarmInput) -> Bool
    let sustainSeconds: Int          // 트리거 지속 시간 (초) — 이 시간 이상 유지해야 활성화
    let hysteresisMargin: Double     // 해제 시 히스테리시스 마진
    let cooldownSeconds: Int         // 해제 후 재활성화 방지 시간 (초)
    let message: String
    let hapticPattern: HapticPattern
    /// v2.2 (cns 레인): 활성인 동안 이 간격(초)마다 같은 햅틱을 다시 낸다 — 최초 진입도 이 경로가 즉시 낸다.
    ///   nil(기본)이면 종전대로 활성화 때 한 번(`hapticFired` 래치)이다. 지금은 CNS 100 % 하나만 쓴다(5분).
    var reAlertIntervalSeconds: TimeInterval? = nil
}

// MARK: - Internal Tracking

private struct AlarmTracker {
    var sustainCounter: Int = 0       // 트리거 조건 유지된 시간 (초)
    var isActive: Bool = false
    var activatedAt: Date? = nil
    var deactivatedAt: Date? = nil    // cooldown 시작 시점
    var hapticFired: Bool = false     // 활성화 시 최초 햅틱 발생 여부
    var lastRepeatedHapticTime: Date? = nil  // CRITICAL 반복 햅틱 마지막 발생 시간
}

// MARK: - Safety Stop After Deco

// 감압 정지를 마친 다이브에서 안전정지를 어떻게 다룰지. 고르는 자리는 AlarmEngine.safetyStopAfterDecoPolicy 한 줄이다.
enum SafetyStopAfterDecoPolicy: Equatable {
    // 감압 정지에서 보낸 시간을 인정하지 않는다 — 의무가 풀리면 3분을 처음부터 센다.
    case fullStop
    // 감압 의무 중 얕은 구간에서 보낸 초를 3분에서 뺀다. 다 채웠으면 정지는 끝난 것이다.
    case creditShallowDecoTime
    // 감압 의무 중 얕은 구간에서 safetyStopDecoSubsumeSec 이상 보냈으면 안전정지를 요구하지 않는다.
    case subsumedByDeco
}

// 정책의 판정(순수 함수). 엔진은 여기서 받은 답만 상태에 옮긴다.
enum SafetyStopAfterDecoRule {

    // 이 관측 틱(1초)을 '얕은 감압 정지 시간'으로 세는가.
    // 구간은 안전정지 진입 수심 이하 ~ 가장 얕은 감압 정지의 정지 구간 하한 이상이다.
    // 하한이 안전정지 하한(3.0 m)이면 3 m 정지를 2.8 m에서 한 다이버가 0초를 받는다.
    // 천장보다 얕은 초와 천장 위반 경보가 서 있는 초는 감압 정지 시간이 아니다 — 세면 천장 위반이 안전정지를 채운다.
    // 천장 비교는 천장 위반 경보와 같은 수심(ceilingReferenceDepth = bypassSnapDepth)으로 한다. 천장이 NaN이면 세지 않는다.
    static func countsShallowDecoSecond(policy: SafetyStopAfterDecoPolicy, depth: Double, decoRequired: Bool,
                                        ceiling: Double, ceilingReferenceDepth: Double,
                                        ceilingViolationActive: Bool) -> Bool {
        guard policy != .fullStop, decoRequired, depth.isFinite else { return false }
        guard !ceilingViolationActive else { return false }
        if !(ceiling <= 0), !(ceilingReferenceDepth >= ceiling) { return false }
        return depth <= DiveThresholds.safetyStopEntryDepth && depth >= DiveThresholds.shallowestDecoStopZoneFloor
    }

    // 감압 정지가 채운 정지를 이 틱에 로그의 '완료'로 남기는가. 의무가 남아 있는 동안에는 아니다 —
    // 남은 감압을 생략하고 출수한 다이브가 '안전정지 완료'로 남는다. 의무가 물속(다이빙 단계, 1.0 m 이상)에서 풀리는 틱이 그 순간이다.
    static func creditedStopLogsComplete(decoOwed: Bool, decoJustCleared: Bool, phaseIsDiving: Bool, depth: Double) -> Bool {
        !decoOwed && decoJustCleared && phaseIsDiving && depth >= DiveThresholds.alarmMinDepth
    }

    // stuck-shallow 종료 확인창과 FSM 강제 종료가 안전정지를 '진행 중 의무'로 보는 수심 하한 — 그 정지가 지금 실제로 줄어드는 구간의 하한이다.
    // 세는 중·멈춘·끝난 정지는 시작할 때 정한 구간, 아직 시작하지 않은 정지는 지금 감압이 풀리면 시작할 구간,
    // 감압 정지가 채운 정지는 가장 얕은 감압 정지 구간의 하한. 인정 초만 보고 정하면 3.0 m 구간에서 세는 정지가
    // 1.5~3.0 m에 얼었을 때 의무로 남아 종료 확인창과 강제 종료를 영영 막는다.
    static func obligationFloor(satisfiedByDeco: Bool, phase: SafetyStopState.Phase, continuesFromDecoStop: Bool,
                                wouldContinueIfDecoClearedNow: Bool) -> Double {
        if satisfiedByDeco { return DiveThresholds.shallowestDecoStopZoneFloor }
        if case .pending = phase { return zoneLowerBound(continuesFromDecoStop: wouldContinueIfDecoClearedNow) }
        return zoneLowerBound(continuesFromDecoStop: continuesFromDecoStop)
    }

    // 감압 의무가 풀린 뒤 시작하는 안전정지의 남은 초. 0이면 정지를 요구하지 않는다.
    static func startSeconds(policy: SafetyStopAfterDecoPolicy, shallowDecoSeconds: Int, totalSeconds: Int) -> Int {
        let credited = max(0, shallowDecoSeconds)
        switch policy {
        case .fullStop:
            return totalSeconds
        case .creditShallowDecoTime:
            return max(0, totalSeconds - credited)
        case .subsumedByDeco:
            return credited >= DiveThresholds.safetyStopDecoSubsumeSec ? 0 : totalSeconds
        }
    }

    // 감압 의무가 풀린 틱에 시작하는 정지가 감압 정지에서 이어지는 정지인가 — 그 정지는 감압 정지 구간까지를 유효 구간으로 본다.
    // 3.0 m를 하한으로 두면 3 m 정지에 떠 있는 다이버가 '너무 얕음'으로 카운트가 얼고 5 m로 내려가라는 지시를 받는다.
    // 다이버가 실제로 가장 얕은 감압 정지에 서 있었을 때만이다: 풀린 틱의 수심이 그 정지 구간 안이고, 그 구간에서 인정받은 초가
    // safetyStopContinuesFromDecoMinSec 이상. 6 m와 3 m 사이를 지나가다 풀렸거나 6 m 정지에서 풀린 정지는 보통 정지(5 m, 3.0~6.0 m)다 —
    // 인정 초는 그대로 뺀다.
    static func continuesFromDecoStop(policy: SafetyStopAfterDecoPolicy, clearingDepth: Double,
                                      shallowStopBandSeconds: Int) -> Bool {
        policy == .creditShallowDecoTime
            && isInShallowestDecoStopZone(depth: clearingDepth)
            && shallowStopBandSeconds >= DiveThresholds.safetyStopContinuesFromDecoMinSec
    }

    // 가장 얕은 감압 정지 구간(3 m ± 1.5 m) 안인가.
    static func isInShallowestDecoStopZone(depth: Double) -> Bool {
        depth.isFinite && depth >= DiveThresholds.shallowestDecoStopZoneFloor
            && depth <= DiveThresholds.shallowestDecoStopZoneTop
    }

    // 안전정지 유효 구간의 하한(m).
    static func zoneLowerBound(continuesFromDecoStop: Bool) -> Double {
        continuesFromDecoStop ? DiveThresholds.shallowestDecoStopZoneFloor
                              : DiveThresholds.safetyStopDepthRange.lowerBound
    }

    // 화면이 말하는 정지 수심(m). 감압 정지에서 이어지는 정지는 다이버가 서 있던 정지 수심을 말한다.
    static func nominalDepth(continuesFromDecoStop: Bool) -> Double {
        continuesFromDecoStop ? DiveThresholds.decoShallowestStopDepth : DiveThresholds.safetyStopNominalDepth
    }

    // 이 수심을 넘는 재하강은 새 다이브 구간이다 — 감압 정지로 얻은 인정 시간을 지우고 3분을 다시 요구한다.
    // 진입 수심(6 m)을 기준으로 쓰면 6 m 감압 정지의 흔들림이 인정 시간을 계속 지운다.
    static func redescentClearsCredit(depth: Double) -> Bool {
        depth.isFinite && depth > DiveThresholds.safetyStopMinDiveDepth
    }

    // 감압 의무가 풀린 틱에 '감압 끝' 손목 신호를 낼 것인가.
    // 남은 안전정지가 있으면 그 정지의 시작 진동이 같은 역할을 하므로 내지 않는다. 수면 구간에서도 내지 않는다.
    static func decoClearedCueFires(decoJustCleared: Bool, phaseIsDiving: Bool, depth: Double, stopOutstanding: Bool) -> Bool {
        decoJustCleared && phaseIsDiving && depth >= DiveThresholds.alarmMinDepth && !stopOutstanding
    }
}

// 다이브가 끝날 때 안전정지에 대해 낼 신호 — 엔진의 로그 판정(loggableCompletion)을 그대로 따른다.
// 화면 값(요구됨 && 미완료)으로 판정하면 감압 정지로 채운 다이브에 '건너뜀' 진동이 난다.
enum SafetyStopEndVerdict: Equatable {
    case completed
    case skipped
    case notApplicable

    static func from(loggableCompletion: Bool?) -> SafetyStopEndVerdict {
        switch loggableCompletion {
        case .some(true): return .completed
        case .some(false): return .skipped
        case .none: return .notApplicable
        }
    }
}

// MARK: - Safety Stop State

struct SafetyStopState: Equatable {
    enum Phase: Equatable {
        case inactive          // 안전정지 불필요
        case pending           // 안전정지 필요 (아직 구간 미진입)
        case counting(Int)     // 카운트다운 중 (남은 초)
        case paused(Int)       // 구간 이탈로 일시정지 (남은 초)
        case completed         // 완료
    }

    var phase: Phase = .inactive
    var targetDepth: Double = 5.0    // meters
    var totalSeconds: Int = 180      // 3분
    var depthMin: Double = 3.0       // 안전정지 유효 수심 하한
    var depthMax: Double = 5.0       // 안전정지 유효 수심 상한 (카운팅 구간 상한)

    // 벽시계 동기화: counting 시작 시점 기록 (백그라운드 gap 보상용)
    var countingStartTime: Date? = nil     // counting 진입 시각
    var countingStartRemaining: Int = 0    // counting 진입 시 남은 초

    // UI 표시 상태 (DiveMainView에서 이관 — Single Source of Truth)
    var showOverlay: Bool = false           // 안전정지 푸터 오버레이 표시
    var showCompleteBanner: Bool = false    // 완료 배너 (3초간 표시)
    var overlayEntryCounter: Int = 0        // 2초 ON 딜레이 카운터
    var gracePauseTime: Date? = nil         // 30초 grace period 시작 시간

    /// v4.0.8 (audit fix S3): 안전정지 미완료 상태에서 surfacing 진입 → 다이빙 종료 시 false 로 로그.
    var wasIncomplete: Bool = false
    /// v4.0.8 (audit fix S3): 미완료 배너 표시 (5초간) — surfacing 전이 시 1회 ON.
    var showIncompleteBanner: Bool = false

    // 감압 의무 중 얕은 감압 정지 구간에서 관측한 초. 10 m를 넘는 재하강에서만 지운다.
    var shallowDecoSeconds: Int = 0
    // 그 가운데 가장 얕은 감압 정지 구간(3 m ± 1.5 m)에서 관측한 초 — 이어지는 정지인지를 가른다. 함께 지운다.
    var shallowStopBandSeconds: Int = 0
    // 지금의 정지가 감압 정지에서 이어진 정지인가(정지를 시작할 때 정한다) — 유효 구간 하한과 표시 수심이 달라진다.
    var continuesFromDecoStop: Bool = false
    // 감압 정지가 안전정지를 채웠다(카운트다운 없이). 완료 배너를 띄우지 않고, 6 m 재하강으로는 되돌리지 않는다.
    var satisfiedByDeco: Bool = false

    // 유효 구간 하한(m) — 엔진의 카운트 판정과 화면의 '구간 안' 표시가 같은 값을 읽는다.
    var zoneLowerBound: Double {
        SafetyStopAfterDecoRule.zoneLowerBound(continuesFromDecoStop: continuesFromDecoStop)
    }

    // 화면과 복귀 배너가 말하는 정지 수심(m).
    var nominalDepth: Double {
        SafetyStopAfterDecoRule.nominalDepth(continuesFromDecoStop: continuesFromDecoStop)
    }

    var isActive: Bool {
        switch phase {
        case .counting, .paused: return true
        default: return false
        }
    }

    /// 남은 초 — v1.1.5 (2026-07, 오너 정책 "미관측 시간은 안전정지로 인정 금지"): 관측 tick 기반.
    ///   이전 벽시계 보정(min(tick, wallClock))은 suspend/코얼레싱 갭 동안 3~6m 밴드 유지 여부를
    ///   관측하지 못한 시간까지 차감(크레딧)했다 — 3m/6m 경계 이탈은 수초 내에도 가능하므로 폐기.
    ///   완료 판정(updateSafetyStop)도 동일하게 tick 기반이라 표시-완료 일관(v1.1.2 버그였던
    ///   '표시 0:00인데 완료 안 됨' 불일치는 두 값이 같은 소스가 되면서 원천 소멸). 갭만큼 정지가
    ///   길어지는 것은 보수 방향(권고 정지 연장).
    var remainingSeconds: Int {
        switch phase {
        case .counting(let s): return s
        case .paused(let s): return s
        default: return 0
        }
    }

    var isCompleted: Bool {
        phase == .completed
    }

    /// 안전정지 필요 여부 (inactive 아닌 모든 상태)
    var isRequired: Bool {
        phase != .inactive
    }

    /// v4.0.8 (audit fix S3): 로그 저장용 — 안전정지 완료/미완료/미해당 판정.
    ///   true  = 완료
    ///   false = 권고 대상이었으나 미완료 (조기 surfacing 등)
    ///   nil   = 안전정지 권고 자체가 없었음
    /// v1.1.7 (2026-09 감사): 이번 다이브에서 안전정지를 완료한 적이 있는가(세션 래치).
    ///   phase는 다이빙 종료(isDiving=false) 시 .inactive로 리셋되는데 로그는 그 뒤에 기록되므로,
    ///   정상 완료한 안전정지가 loggableCompletion==nil('권고 자체가 없었음')로 남았다.
    ///   완료 사실을 phase와 별개로 래치해 로그가 진실을 담게 한다.
    var didCompleteThisDive: Bool = false

    // 감압 정지가 채운 정지의 '완료' 단계는 표시용이다 — 로그의 완료는 의무가 물속에서 풀린 틱에 선 래치만 본다.
    var loggableCompletion: Bool? {
        if didCompleteThisDive || (isCompleted && !satisfiedByDeco) { return true }
        if wasIncomplete { return false }
        return nil
    }
}

// MARK: - AlarmEngine

@MainActor
final class AlarmEngine {

    // MARK: - Output
    private(set) var activeAlarms: [ActiveAlarm] = []
    private(set) var bannerState: AlarmBannerState = .idle
    private(set) var hapticQueue: [HapticEvent] = []
    private(set) var safetyStop: SafetyStopState = SafetyStopState()

    // MARK: - Internal
    /// v4.0.8 (audit fix S3): 안전정지 미완료 검출용 — 직전 tick의 phase 추적.
    private var previousPhase: DivePhaseV2 = .idle

    // 이번 다이브에 감압 의무가 한 번이라도 있었는가. 감압 다이브는 출수 때 안전정지 '미완료' 경고를 내지 않는다 —
    // 감압 정지를 마친 다이버에게 거짓 경고가 된다. 안전정지를 요구할지는 safetyStopAfterDecoPolicy가 따로 정한다.
    private var decoEverRequiredThisDive: Bool = false

    // 감압 정지를 마친 다이브의 안전정지 정책 — 바꾸려면 이 한 줄만 고친다.
    static let safetyStopAfterDecoPolicy: SafetyStopAfterDecoPolicy = .creditShallowDecoTime
    // 엔진이 실제로 따르는 정책. 운영은 위 상수 그대로이고, 테스트가 세 정책을 같은 엔진으로 돌리는 이음매다.
    var afterDecoPolicy: SafetyStopAfterDecoPolicy = AlarmEngine.safetyStopAfterDecoPolicy
    // 직전 틱의 감압 의무 — 의무가 풀리는 틱을 한 번만 잡는다.
    private var previousDecoRequired: Bool = false
    // 감압 의무가 남은 지금 이 수심에서 풀린다면 시작할 정지가 이어지는 정지인가(직전 틱 기준).
    private var pendingStopWouldContinue: Bool = false

    // stuck-shallow 종료 확인창(DiveMainView)과 FSM(StateEngineInput)이 안전정지를 진행 중인 의무로 보는 수심 하한 —
    // 정지가 지금 실제로 줄어드는 구간의 하한과 같다.
    var safetyStopObligationFloor: Double {
        SafetyStopAfterDecoRule.obligationFloor(satisfiedByDeco: safetyStop.satisfiedByDeco,
                                                phase: safetyStop.phase,
                                                continuesFromDecoStop: safetyStop.continuesFromDecoStop,
                                                wouldContinueIfDecoClearedNow: pendingStopWouldContinue)
    }
    private var trackers: [String: AlarmTracker] = [:]
    private let rules: [AlarmRule]

    /// v3.3: 사용자가 인지한 알람 ID (acknowledge 처리됨)
    /// 동일 알람이 지속되는 동안 반복 햅틱/깜빡임 억제
    /// 새 알람 발생 또는 현재 알람 해제 시 자동 초기화
    private var acknowledgedAlarmId: String? = nil

    /// v1.1.4 (2026-06, 안전): acknowledge 시각. acknowledge는 '영구'가 아니라 임시 억제여야 한다 —
    /// criticalReAlertInterval 경과 후 ack를 해제해 반복 햅틱 + 배너 깜빡임을 재개(수중 놓침 방지).
    /// PPO₂/ceiling 위반/급상승/수심한계/센서상실 등 critical이 한 번의 탭으로 영구 무음화되던 문제 수정.
    private var acknowledgedAt: Date? = nil
    /// critical 알람 재알림 간격(초) — ack 후 이 시간이 지나면 다시 알림.
    private let criticalReAlertInterval: TimeInterval = 30

    // Safety stop hysteresis counters
    private var safetyStopEntryCounter: Int = 0
    private var safetyStopExitCounter: Int = 0

    // ★ v1.1: Alarm deduplication — 3초 debounce + 우선순위 시스템
    // 동일 알람 3초 이내 재발생 금지
    private var lastHapticFireTimes: [String: Date] = [:]
    static let hapticDebounceSeconds: TimeInterval = 3.0
    // SENSOR DELAY(주의) 햅틱의 최소 간격. 권한 한계 아래에서 수심 배달이 20초 주기이면 이 주의가 주기마다
    // 풀렸다 다시 선다 — 그때마다 울리면 다이브 내내 20초마다 진동한다. 칩은 줄이지 않고 진동만 줄인다.
    static let sensorDelayHapticMinInterval: TimeInterval = 60
    // 배달이 이보다 오래 끊기면 일상 배달 주기가 아니라 끊김이다. 그 에피소드에는 SENSOR DELAY 햅틱을 한 번 더 낸다 —
    // 60 s 최소 간격과 무관하게. 앞 주기의 햅틱이 간격을 차지하면 끊김의 첫 진동이 SENSOR LOST까지 밀린다.
    // 일상 주기(권한 한계 아래 HealthKit 20 s)에 여유를 둔다: 임계가 주기와 같으면 20 s를 조금 넘는 배달 간격 — 21~25 s 주기,
    // 또는 2 s 격자로 다시 묻는 펌프가 20 s 주기를 19·21 s로 받는 경우 — 이 주기마다 한 번씩 더 울린다.
    // 통합 시계 나이가 아니라 배달 나이로 잰다: 측정이 5 s 넘게 늦게 오면 시계는 주기마다 임계를 넘어 일상 주기도 진동한다.
    static let sensorDelayEpisodeEscalationAge: TimeInterval = 25
    // SENSOR LOST 규칙의 유지 틱 수(아래 규칙 주석).
    static let sensorLostSustainTicks = 1
    // 이번 SENSOR DELAY 에피소드에서 그 한 번을 이미 냈는가. 주의가 풀리면 내린다.
    private var sensorDelayEpisodeEscalated = false
    // 이번 틱의 SENSOR DELAY 햅틱이 에피소드 한 번이라 60 s 최소 간격을 지나는가(applyHapticDeduplication이 읽는다).
    private var sensorDelayEscalationThisTick = false

    // MARK: v2.2 (cns 레인, 오너 결정 2026-09-27 §3): CNS 100 %는 다이브 끝까지 치명이다

    /// 이번 다이브에서 CNS가 100 %(NOAA 1회 노출 한계)에 **닿은 적이 있는가** — reset()(다이브 시작)에서만 내린다.
    ///   다이브 중 CNS는 줄지 않지만, 규칙은 수면 게이트(1 m 미만·surfacing·다이브 전 3초)의 clearAll()에서 지워졌다가
    ///   쿨다운 뒤 다시 켜졌다 — '잠깐 떴다 사라지는 경고'였다. 이 래치가 있는 동안 CNS 치명 알람은 clearAll()이 지우지 않고
    ///   (clearAll 참조), 칩은 이 값에서 `AlarmCauseChipPolicy.Kind.cnsCritical`을 얻는다(규칙이 아직 평가되지 않은 수면에서도).
    private(set) var cnsCriticalLatched = false
    /// 2.2 통합 w1: 래치가 **선 시각** — 칩 중재(AlarmCauseChipPolicy.actionableWarningNewerThanCnsLatch)가 '래치 뒤에 새로 뜬,
    ///   지금 행동할 수 있는 경고'를 가리는 기준이다. ActiveAlarm.activatedAt과 같은 시계(Date())로 래치가 설 때 **한 번만** 찍고
    ///   reset()(다음 다이브)에서만 지운다 — 래치 중에 다시 찍으면 래치 전부터 켜져 있던 경고가 '새 경고'가 된다.
    private(set) var cnsCriticalLatchedAt: Date? = nil
    /// 주기 재알림 규칙(`reAlertIntervalSeconds`)의 마지막 햅틱 시각 — **다이브 단위**(reset()에서만 지운다).
    ///   clearAll()이 지우지 않으므로 수면에서 잠깐 떴다 재하강해도 5분 주기가 처음부터 다시 시작하지 않는다.
    private var reAlertLastFiredAt: [String: Date] = [:]
    /// 주기 재알림이 '기한'이 된 시각 — 같은 틱에 다른 햅틱이 있으면 한 틱씩 미룬다(아래 appendReAlertHapticsIfDue).
    private var reAlertDueSince: [String: Date] = [:]
    /// 주기 재알림을 다른 햅틱 때문에 미룰 수 있는 최대 시간(초). 넘으면 같이 넣고 dedup(레벨 우선)에 맡긴다.
    static let reAlertMaxDeferSeconds: TimeInterval = 5
    /// CNS 100 % 재알림 간격(초) — 오너 결정 '기본 5분'. 매 샘플 진동 금지.
    static let cnsCriticalReAlertSeconds: TimeInterval = 300
    // 햅틱 시각(dedup 최소 간격·안전정지 30초 cadence·주기 재알림·치명 3초 반복)과 규칙 쿨다운이 쓰는 시계. 운영은 항상 `Date()`다.
    // 이 시각들은 같은 시계를 봐야 한다 — 일부만 테스트의 가짜 시계로 가면 debounce가 재알림을 삼키거나 쿨다운이 끝나지 않는다.
    // 인지·안전정지 앵커·활성 알람(ActiveAlarm)의 시각은 Date()를 그대로 쓴다.
    var clock: () -> Date = { Date() }

    /// 알람 우선순위: ceiling > ascent > safety > depth > (v2.2) CNS
    /// 동시 활성 시 최고 우선순위만 haptic 발생
    private static let alarmPriority: [AlarmType: Int] = [
        .deco: 4,       // ceiling (최고)
        .ppo2: 4,       // PPO2 = ceiling급
        .ascentRate: 3, // ascent
        .depthLimit: 3, // 수심계 40m 한계 (v1.2 2026-06 실사용 잔여) — ascent급, deco/ppo2보다 낮게
        .safetyStop: 2, // safety
        .ndl: 1,        // depth/NDL
        .sensor: 0,     // 최저
        // v2.2 (lane B): CNS는 **같은 레벨의 어떤 원인보다도 아래**다. 다이브 중 CNS는 줄지 않아 규칙이 한 번 걸리면
        //   다이브 끝까지 남는다 — 그 '배경' 상태가 같은 레벨에 새로 뜬 행동 가능한 원인(PPO₂·천장·급상승·NDL·센서 상실)을
        //   칩·배너에서 가리면 안 된다. 레벨 우선 규칙은 그대로라 CNS 치명(100 %)은 다른 원인의 경고보다는 위다.
        //   PPO₂ 치명·천장 위반은 CNS 치명보다 항상 위다(CnsAlarmTests가 활성화 순서와 무관하게 고정).
        //   80 % 규칙은 caution이다(아래 규칙 주석) — warning 이상을 요구하는 배너·수심색·칩 판정에 아예 들어가지 않는다.
        .cns: -1
    ]

    /// 최상위 알람 — 레벨 우선, 동률이면 우선순위 테이블(deco/ppo2 > ascent > safety > ndl > sensor > cns).
    ///   배너/원인칩이 같은 심각도의 더 중요한 원인(예: ASC vs PPO₂ critical)을 놓치지 않도록.
    var topPriorityAlarm: ActiveAlarm? {
        activeAlarms.max { a, b in
            if a.level != b.level { return a.level < b.level }
            return (Self.alarmPriority[a.type] ?? 0) < (Self.alarmPriority[b.type] ?? 0)
        }
    }

    // MARK: - Constants (DiveThresholds 참조)
    private static var safetyStopMinDiveDepth: Double { DiveThresholds.safetyStopMinDiveDepth }
    private static var safetyStopEntryDepth: Double { DiveThresholds.safetyStopEntryDepth }
    private static var safetyStopDepthMin: Double { DiveThresholds.safetyStopDepthRange.lowerBound }
    private static var safetyStopDepthMax: Double { DiveThresholds.safetyStopDepthRange.upperBound }
    private static let safetyStopEntryHysteresis: Int = 2
    private static let safetyStopExitHysteresis: Int = 3

    // MARK: - Init

    init() {
        self.rules = AlarmEngine.buildRules()

        // 모든 규칙에 대한 트래커 초기화
        for rule in rules {
            let key = Self.ruleKey(rule.type, rule.level)
            trackers[key] = AlarmTracker()
        }
    }

    // MARK: - Public API

    /// 매 초 호출. 현재 입력값으로 모든 알람 평가.
    ///
    /// v2.2: depth < 1.0m 구간에서 알람 평가 완전 차단
    /// v2.3: phase == .diving 필수 — surfacing/idle/armed/postDive에서 알람 완전 차단
    ///       수면 근처(0~1m) 센서 노이즈로 인한 진동 반복 제거
    func tick(_ input: AlarmInput) {
        hapticQueue.removeAll()
        sensorDelayEscalationThisTick = false

        // v2.2 (cns 레인): CNS 100 % 래치 — 다이브 중(isDiving) 한 번이라도 닿으면 다이브 끝(reset)까지. 게이트보다 **먼저**
        //   본다: 수면(1 m 미만)·surfacing·다이브 전 3초에서도 칩이 사라지지 않게. isDiving == false(Ready·hold·복구 대기)에서는
        //   래치하지 않는다 — 그 상태들의 CNS는 이번 다이브의 적산값이 아니다.
        if input.isDiving && input.cnsPercent >= OxygenToxicity.cnsCriticalPercent {
            if !cnsCriticalLatched { cnsCriticalLatchedAt = Date() }   // 2.2 통합 w1: 래치가 선 시각(한 번만)
            cnsCriticalLatched = true
        }

        // v1.1.4 (2026-06): 이번 다이브에 감압 의무가 있었는지 누적(매 틱). 종료 시점엔 deco가 이미
        //   해제됐을 수 있으므로 전 구간 이력을 모은다. (deco→안전정지 대체 판정용)
        if input.decoRequired { decoEverRequiredThisDive = true }

        // v4.0.8 (audit fix S3): 안전정지 미완료 검출.
        //   다이빙 phase에서 surfacing/idle/postDive 등으로 전이될 때 안전정지가 카운팅/대기 중이면
        //   "Safety stop incomplete" CAUTION 햅틱 + 5초 배너. 다이빙 종료 시 wasIncomplete=true 로 로그.
        if previousPhase == .diving && input.phase != .diving {
            switch safetyStop.phase {
            case .counting, .paused, .pending:
                // 감압 의무가 있었던 다이브는 '미완료' 경고·햅틱을 내지 않고 로그에도 미완료로 남기지 않는다.
                // 남은 정지를 세는 일은 updateSafetyStop이 정책대로 계속한다.
                if !decoEverRequiredThisDive {
                    safetyStop.wasIncomplete = true
                    safetyStop.showIncompleteBanner = true
                    hapticQueue.append(HapticEvent(
                        alarmType: .safetyStop,
                        level: .caution,
                        pattern: .double
                    ))
                }
            case .completed, .inactive:
                break
            }
        }
        previousPhase = input.phase

        // v2.3: Phase Guard — diving phase에서만 알람 평가
        // surfacing, idle, armed, postDive → 알람 즉시 해제 + 안전정지만 업데이트
        guard input.phase == .diving else {
            clearAll()
            updateSafetyStop(input)
            // v2.0 (2026-09, 전체 감사): 조기반환 경로도 dedup 패스를 거친다. updateSafetyStop이
            //   여기서 햅틱을 넣을 수 있는데(안전정지 '너무 얕음' 경고), 종전에는 이 경로가
            //   applyHapticDeduplication을 건너뛰어 **발화 시각이 한 번도 기록되지 않았다** —
            //   3초 debounce도 30초 cadence도 성립할 수 없었다.
            applyHapticDeduplication()
            updateBanner()
            return
        }

        guard input.isDiving else {
            clearAll()
            updateSafetyStop(input)
            // v2.0 (2026-09, 전체 감사): 조기반환 경로도 dedup 패스를 거친다. updateSafetyStop이
            //   여기서 햅틱을 넣을 수 있는데(안전정지 '너무 얕음' 경고), 종전에는 이 경로가
            //   applyHapticDeduplication을 건너뛰어 **발화 시각이 한 번도 기록되지 않았다** —
            //   3초 debounce도 30초 cadence도 성립할 수 없었다.
            applyHapticDeduplication()
            updateBanner()
            return
        }

        // v2.2: 수면 근처 알람 완전 차단 — 0~1m 구간 진동 0회 목표
        // 안전정지는 수심 상관없이 항상 업데이트 (3~6m에서만 활성화되므로 무해)
        // v1.1.4 (2026-07, 안전 리뷰 P1): 게이트를 표시 수심(depth) 단독 → max(depth, bypassSnapDepth)로.
        //   표시 수심은 센서 stuck 5초 후 surface snap으로 0 부근에 고정될 수 있는데, 그 상태에서 이
        //   가드가 조기 반환하면 '스냅 면역'으로 설계된 bypassSnapDepth 기반 CRITICAL(천장 위반 v4.0.8 S1,
        //   40m 한계, PPO2 ALARM-001)의 평가 자체가 스킵되고 clearAll()이 활성 알람까지 지워 — 깊은 수중에서
        //   경보가 무음화됐다. 진짜 수면(둘 다 <1m)에서는 기존과 동일하게 차단(스팸 방지 목표 불변),
        //   bypass가 깊이를 들고 있으면 평가 지속(보수 방향 — 절대 덜 평가하지 않음).
        guard max(input.depth, input.bypassSnapDepth) >= DiveThresholds.alarmMinDepth else {
            clearAll()
            updateSafetyStop(input)
            // v2.0 (2026-09, 전체 감사): 조기반환 경로도 dedup 패스를 거친다. updateSafetyStop이
            //   여기서 햅틱을 넣을 수 있는데(안전정지 '너무 얕음' 경고), 종전에는 이 경로가
            //   applyHapticDeduplication을 건너뛰어 **발화 시각이 한 번도 기록되지 않았다** —
            //   3초 debounce도 30초 cadence도 성립할 수 없었다.
            applyHapticDeduplication()
            updateBanner()
            return
        }

        // v2.5: 센서 안정화 보호 구간 — 다이빙 진입 후 최초 3초 동안 알람 차단
        // 센서 초기화 시 depth spike가 발생할 수 있어 안정화 대기
        guard input.diveSeconds >= DiveThresholds.sensorStabilizationSec else {
            clearAll()
            updateSafetyStop(input)
            // v2.0 (2026-09, 전체 감사): 조기반환 경로도 dedup 패스를 거친다. updateSafetyStop이
            //   여기서 햅틱을 넣을 수 있는데(안전정지 '너무 얕음' 경고), 종전에는 이 경로가
            //   applyHapticDeduplication을 건너뛰어 **발화 시각이 한 번도 기록되지 않았다** —
            //   3초 debounce도 30초 cadence도 성립할 수 없었다.
            applyHapticDeduplication()
            updateBanner()
            return
        }

        evaluateRules(input)
        updateSafetyStop(input)
        appendSensorDelayEscalationIfDue(input)
        appendReAlertHapticsIfDue(now: clock())   // v2.2 (cns 레인): 주기 재알림은 다른 햅틱을 다 모은 **뒤**에 판단한다
        applyHapticDeduplication()
        updateBanner()
    }

    // SENSOR DELAY 에피소드가 배달 주기를 넘겼다(배달 나이 > sensorDelayEpisodeEscalationAge, 아직 SENSOR LOST 전) — 그 에피소드에
    // 햅틱을 한 번 낸다. 일상 주기의 주의는 진동이 60 s에 한 번이라, 끊김이 그 안에 시작되면 첫 진동이 SENSOR LOST까지 없다.
    private func appendSensorDelayEscalationIfDue(_ input: AlarmInput) {
        guard trackers[Self.ruleKey(.sensor, .caution)]?.isActive == true else {
            sensorDelayEpisodeEscalated = false
            return
        }
        guard !sensorDelayEpisodeEscalated, input.sensorStatus == .stale,
              input.depthDeliveryAge > Self.sensorDelayEpisodeEscalationAge else { return }
        sensorDelayEpisodeEscalated = true
        sensorDelayEscalationThisTick = true
        hapticQueue.append(HapticEvent(alarmType: .sensor, level: .caution, pattern: .single))
    }

    /// v2.2 (cns 레인, 오너 결정 2026-09-27 §3): 주기 재알림 규칙(CNS 100 %)의 햅틱 — **최초 진입 즉시, 활성인 동안 간격마다**.
    ///
    ///   · 수면 게이트(1 m 미만·surfacing·다이브 전 3초)에서는 부르지 않는다 — 이 함수는 평가 경로에만 있다. 시각(칩·빨간 값)은
    ///     래치로 남고, 수면에서 진동을 이어 가지 않는다.
    ///   · **같은 틱에 다른 햅틱이 있으면 미룬다**(최대 `reAlertMaxDeferSeconds`). dedup은 한 틱에 한 개(레벨 우선)만 남기므로,
    ///     미루지 않으면 다이브 끝까지 걸려 있는 CNS 치명이 그 틱에 새로 뜬 경고(NDL·급상승 등)의 **첫 햅틱**을 빼앗는다.
    ///     더 높은 위험(PPO₂ 치명 등)은 그렇게 즉시 따로 울리고, CNS는 다음 빈 틱에 울린다.
    ///   · 기록(`reAlertLastFiredAt`)은 다이브 단위다 — 수면에서 잠깐 지워졌다 다시 켜져도 주기가 처음부터 시작하지 않는다.
    private func appendReAlertHapticsIfDue(now: Date) {
        for rule in rules {
            guard let interval = rule.reAlertIntervalSeconds else { continue }
            let key = Self.ruleKey(rule.type, rule.level)
            guard trackers[key]?.isActive == true else {
                reAlertDueSince[key] = nil
                continue
            }
            let due = reAlertLastFiredAt[key].map { now.timeIntervalSince($0) >= interval } ?? true
            guard due else { continue }
            let dueSince = reAlertDueSince[key] ?? now
            reAlertDueSince[key] = dueSince
            guard hapticQueue.isEmpty || now.timeIntervalSince(dueSince) >= Self.reAlertMaxDeferSeconds else { continue }
            hapticQueue.append(HapticEvent(alarmType: rule.type, level: rule.level, pattern: rule.hapticPattern))
            reAlertLastFiredAt[key] = now
            reAlertDueSince[key] = nil
        }
    }

    /// v2.2 (cns 레인): 활성화 햅틱을 낼 것인가 — CNS 80 % **주의**만 사용자 설정으로 끌 수 있다(오너 결정 §3).
    ///   다른 모든 규칙과 CNS 100 %는 여기서 항상 참이다(치명 햅틱은 숨기는 설정을 만들지 않는다).
    static func activationHapticAllowed(type: AlarmType, level: AlarmLevel, input: AlarmInput) -> Bool {
        if type == .cns && level == .caution { return input.cnsCautionAlertEnabled }
        return true
    }

    /// ★ v1.1: Haptic 중복 방지 — 3초 debounce + 우선순위 필터링
    private func applyHapticDeduplication() {
        let now = clock()   // v2.2 (cns 레인): 주기 재알림과 같은 시계(운영은 Date())

        // 1. 같은 알람의 최소 간격(기본 3초, SENSOR DELAY 주의는 60초 — 배달 주기를 넘긴 에피소드의 한 번은 3초) 안의 재발화 제거
        hapticQueue = hapticQueue.filter { event in
            let key = "\(event.alarmType.rawValue)_\(event.level.rawValue)"
            let escalation = sensorDelayEscalationThisTick && event.alarmType == .sensor && event.level == .caution
            let minimumInterval = escalation ? Self.hapticDebounceSeconds
                                             : Self.hapticDebounce(type: event.alarmType, level: event.level)
            if let lastFire = lastHapticFireTimes[key], now.timeIntervalSince(lastFire) < minimumInterval {
                return false
            }
            return true
        }

        // 2. 동시 활성 시 최상위 1개만 허용 — 레벨 우선, 동률이면 타입 우선순위(topPriorityAlarm과 동일 기준, MED).
        //    (이전: 타입 우선순위만 비교 → 같은 틱의 CRITICAL이 '타입'이 더 높은 비-CRITICAL에 밀려 묵음되어
        //     배너[레벨 우선]와 햅틱[타입 우선]이 어긋났음)
        if hapticQueue.count > 1 {
            if let top = hapticQueue.max(by: { a, b in
                if a.level != b.level { return a.level < b.level }
                return (Self.alarmPriority[a.alarmType] ?? 0) < (Self.alarmPriority[b.alarmType] ?? 0)
            }) {
                // 밀려난 치명 반복 햅틱은 다음 틱에 다시 시도한다. 반복 기준 시각(lastRepeatedHapticTime)은 큐에 넣을 때 이미
                //   찍혔는데, 같은 3 s 박자로 도는 더 높은 치명 반복(천장 위반 등)이 매번 이기면 센서 상실의 진동이 영영 삼켜진다.
                for dropped in hapticQueue where dropped.pattern == .repeated && dropped.level == .critical
                    && !(dropped.alarmType == top.alarmType && dropped.level == top.level) {
                    trackers[Self.ruleKey(dropped.alarmType, dropped.level)]?.lastRepeatedHapticTime = nil
                }
                hapticQueue = [top]
            }
        }

        // 3. 발생 시간 기록
        for event in hapticQueue {
            let key = "\(event.alarmType.rawValue)_\(event.level.rawValue)"
            lastHapticFireTimes[key] = now
        }
    }

    // 같은 알람 햅틱의 최소 간격. 60 s는 SENSOR DELAY(주의) 하나다 — SENSOR LOST(치명)의 3 s 반복은 이 간격을 지나야 울린다.
    static func hapticDebounce(type: AlarmType, level: AlarmLevel) -> TimeInterval {
        if type == .sensor && level == .caution { return sensorDelayHapticMinInterval }
        return hapticDebounceSeconds
    }

    /// 다이빙 시작 시 리셋
    func reset() {
        activeAlarms.removeAll()
        bannerState = .idle
        hapticQueue.removeAll()
        safetyStop = SafetyStopState()
        safetyStopEntryCounter = 0
        safetyStopExitCounter = 0
        lastHapticFireTimes.removeAll()
        // v3.4 R1: acknowledge 상태도 리셋 (새 다이빙 시작 시 깨끗한 상태)
        acknowledgedAlarmId = nil
        acknowledgedAt = nil
        // v4.0.8 (S3): phase 트래커도 초기화 — 새 다이빙은 idle에서 시작
        previousPhase = .idle
        // v1.1.4: 새 다이브는 감압 이력 없음에서 시작
        decoEverRequiredThisDive = false
        previousDecoRequired = false
        pendingStopWouldContinue = false
        // v2.2 (cns 레인): CNS 100 % 래치와 재알림 주기는 다이브 단위 — 새 다이브에서만 내린다.
        cnsCriticalLatched = false
        cnsCriticalLatchedAt = nil
        reAlertLastFiredAt.removeAll()
        reAlertDueSince.removeAll()
        sensorDelayEpisodeEscalated = false
        sensorDelayEscalationThisTick = false

        for key in trackers.keys {
            trackers[key] = AlarmTracker()
        }
    }

    /// 안전정지 완료 배너 해제 (3초 후 DiveMainView에서 호출)
    func clearSafetyStopCompleteBanner() {
        safetyStop.showCompleteBanner = false
        safetyStop.showOverlay = false
    }

    /// v4.0.8 (audit fix U5): 안전정지 미완료 배너 해제 (5초 후 DiveMainView에서 호출).
    /// wasIncomplete 플래그는 다이빙 종료 시 로그용으로 유지.
    func clearSafetyStopIncompleteBanner() {
        safetyStop.showIncompleteBanner = false
    }

    // MARK: - Rule Evaluation

    private func evaluateRules(_ input: AlarmInput) {
        // v1.1.4 (2026-06, 사용자 리포트): 안전정지 카운트다운 중에는 NDL 알람을 억제한다.
        //   NDL(무감압 한계)은 '바닥 단계'에서 상승을 유도하는 경고인데, 이미 3-6m로 상승해 안전정지를
        //   수행 중인 다이버에겐 조치 불가·비관련이고 반복 햅틱/칩만 혼선을 준다("안전정지 중 NDL 알람이
        //   계속 뜨고 진동이 지속됨"). 안전정지 카운트다운은 !decoRequired에서만 진행되므로(감압 중엔 카운트
        //   정지) NDL 억제가 실제 감압 경고를 가리지 않는다 — 감압 의무는 별도 DECO 알람이 담당하고,
        //   상승속도/PPO₂/센서 등 다른 안전 알람도 영향 없음. .pending/.paused는 제외(바닥 재하강 가능성 →
        //   NDL 경고 유지). 억제 시 이미 활성인 NDL 알람도 cleared로 즉시 해제되어 칩·반복 햅틱이 멈춘다.
        let safetyStopCounting: Bool = {
            if case .counting = safetyStop.phase { return true }
            return false
        }()

        // v1.1.4 (2026-06, 안전): acknowledge 만료 → ack 해제. critical 알람은 한 번의 탭으로 영구 무음화되면
        //   안 되므로(수중에서 non-flashing 배너는 놓치기 쉬움), criticalReAlertInterval 경과 시 ack를 풀어
        //   반복 햅틱(아래 게이트)과 배너 깜빡임(updateBanner)을 재개한다. 조건이 남아 있으면 다시 알린다.
        //   다시 acknowledge하면 acknowledgedAt이 갱신되어 또 한 주기 억제 → '탭→30초 무음→재알림' 반복.
        if let ackAt = acknowledgedAt, Date().timeIntervalSince(ackAt) >= criticalReAlertInterval {
            acknowledgedAlarmId = nil
            acknowledgedAt = nil
        }

        for rule in rules {
            let key = Self.ruleKey(rule.type, rule.level)
            var tracker = trackers[key] ?? AlarmTracker()

            let ndlSuppressed = (rule.type == .ndl && safetyStopCounting)
            let triggered = !ndlSuppressed && rule.triggerCondition(input)
            let cleared = ndlSuppressed || rule.clearCondition(input)

            if tracker.isActive {
                // 활성 상태 → 해제 조건 체크
                if cleared {
                    tracker.isActive = false
                    tracker.deactivatedAt = clock()
                    tracker.sustainCounter = 0
                    tracker.hapticFired = false
                    tracker.lastRepeatedHapticTime = nil
                    removeAlarm(key)
                }
            } else {
                // 비활성 상태 → 쿨다운 체크
                if let deactivated = tracker.deactivatedAt {
                    let elapsed = clock().timeIntervalSince(deactivated)
                    if elapsed < Double(rule.cooldownSeconds) {
                        // 쿨다운 중 — 트리거 무시
                        tracker.sustainCounter = 0
                        trackers[key] = tracker
                        continue
                    }
                }

                // 트리거 조건 체크
                if triggered {
                    tracker.sustainCounter += 1
                    if tracker.sustainCounter >= rule.sustainSeconds {
                        // sustain 기간 도달 → 활성화
                        tracker.isActive = true
                        tracker.activatedAt = clock()   // 치명 반복 햅틱의 첫 기준 — dedup과 같은 시계
                        tracker.deactivatedAt = nil

                        let alarm = ActiveAlarm(
                            id: key,
                            type: rule.type,
                            level: rule.level,
                            // v2.1: 수심 한계 문구의 %@(40M / 131FT)는 활성화 시점에 채운다 — 규칙은 앱이 뜰 때 한 번
                            //   만들어지는 상수라 거기서 단위를 굳히면 설정 변경이 반영되지 않는다.
                            message: AlarmDepthText.resolve(rule.message, type: rule.type,
                                                            unit: WatchSettingsManager.shared.settings.depthUnit),
                            activatedAt: Date()
                        )
                        addAlarm(alarm)

                        // 햅틱 발생 (최초 1회)
                        // v2.2 (cns 레인): 주기 재알림 규칙(reAlertIntervalSeconds)은 최초 진입도 appendReAlertHapticsIfDue가 낸다
                        //   (같은 틱의 다른 햅틱을 먼저 보내려고). CNS 80 % 주의는 사용자 설정으로 햅틱만 끌 수 있다.
                        if !tracker.hapticFired {
                            tracker.hapticFired = true
                            if rule.reAlertIntervalSeconds == nil,
                               Self.activationHapticAllowed(type: rule.type, level: rule.level, input: input) {
                                hapticQueue.append(HapticEvent(
                                    alarmType: rule.type,
                                    level: rule.level,
                                    pattern: rule.hapticPattern
                                ))
                            }
                        }
                    }
                } else {
                    tracker.sustainCounter = 0
                }
            }

            // CRITICAL 반복 햅틱 (활성 상태 & 3초 간격 — 타임스탬프 기반)
            // v3.3: 사용자가 acknowledge 했으면 반복 햅틱 억제
            if tracker.isActive && rule.level == .critical && rule.hapticPattern == .repeated {
                let alarmId = "\(rule.type.rawValue)_\(rule.level.rawValue)"
                let isAcknowledged = (acknowledgedAlarmId == alarmId)

                if !isAcknowledged {
                    let now = clock()   // dedup 최소 간격과 같은 시계 — 둘이 다르면 3초 반복이 dedup에 삼켜질 수 있다
                    let lastHaptic = tracker.lastRepeatedHapticTime ?? tracker.activatedAt ?? now
                    if now.timeIntervalSince(lastHaptic) >= 3.0 {
                        hapticQueue.append(HapticEvent(
                            alarmType: rule.type,
                            level: rule.level,
                            pattern: .repeated
                        ))
                        tracker.lastRepeatedHapticTime = now
                    }
                }
            }

            trackers[key] = tracker
        }
    }

    // MARK: - Safety Stop

    private func updateSafetyStop(_ input: AlarmInput) {
        guard input.isDiving else {
            // 다이브가 끝나면 안전정지를 비운다(완료 포함 — 다음 다이브는 새 세션).
            // 로그용 래치(didCompleteThisDive·wasIncomplete)는 로그가 기록된 뒤 reset()에서만 지운다.
            safetyStop.phase = .inactive
            safetyStop.showOverlay = false
            safetyStop.overlayEntryCounter = 0
            safetyStop.gracePauseTime = nil
            safetyStop.shallowDecoSeconds = 0
            safetyStop.shallowStopBandSeconds = 0
            safetyStop.continuesFromDecoStop = false
            safetyStop.satisfiedByDeco = false
            safetyStopEntryCounter = 0
            safetyStopExitCounter = 0
            previousDecoRequired = false
            pendingStopWouldContinue = false
            return
        }

        // 감압 의무 중에는 안전정지를 세지 않는다 — 그동안 화면과 진동은 감압 정지의 것이다.
        let decoBlocked = input.decoRequired
        let decoJustCleared = previousDecoRequired && !decoBlocked
        previousDecoRequired = decoBlocked
        let policy = afterDecoPolicy

        // 감압 의무 중 얕은 정지 구간에서 관측한 1초를 센다. 10 m를 넘는 재하강은 그 시간을 지운다.
        // 천장 위반 경보는 이 함수 앞의 evaluateRules가 이번 틱 입력으로 이미 판정했다.
        if SafetyStopAfterDecoRule.redescentClearsCredit(depth: input.depth) {
            clearDecoCreditOnRedescent()
        } else if SafetyStopAfterDecoRule.countsShallowDecoSecond(
                    policy: policy, depth: input.depth, decoRequired: decoBlocked,
                    ceiling: input.ceiling, ceilingReferenceDepth: input.bypassSnapDepth,
                    ceilingViolationActive: trackers[Self.ruleKey(.deco, .critical)]?.isActive == true) {
            safetyStop.shallowDecoSeconds += 1
            if SafetyStopAfterDecoRule.isInShallowestDecoStopZone(depth: input.depth) {
                safetyStop.shallowStopBandSeconds += 1
            }
        }

        // 이 수심에서 의무가 풀리면 이어지는 정지인가. 실제로 쓰는 것은 의무가 풀린 틱의 판정뿐이다.
        let clearsAtShallowStop = SafetyStopAfterDecoRule.continuesFromDecoStop(
            policy: policy, clearingDepth: input.depth, shallowStopBandSeconds: safetyStop.shallowStopBandSeconds)
        pendingStopWouldContinue = decoBlocked && clearsAtShallowStop

        // 지금 정지를 시작한다면 남는 초 — 감압 정지 시간을 정책대로 반영한 값이다.
        let startSeconds = SafetyStopAfterDecoRule.startSeconds(policy: policy,
                                                                shallowDecoSeconds: safetyStop.shallowDecoSeconds,
                                                                totalSeconds: safetyStop.totalSeconds)
        let zoneMin = safetyStop.zoneLowerBound

        switch safetyStop.phase {
        case .inactive:
            // 10 m 이상 내려간 다이브만 안전정지를 요구한다. 감압 정지가 대신한 다이브는 다시 무장하지 않는다.
            if !safetyStop.satisfiedByDeco && input.maxDepthReached >= Self.safetyStopMinDiveDepth {
                safetyStop.phase = .pending
            }

        case .pending:
            // 감압 정지가 정지를 이미 채웠으면 의무가 풀리기를 기다리지 않고 끝낸다 —
            // 기다리면 의무가 풀리는 순간 예정 정지가 화면에 다시 뜬다.
            if startSeconds <= 0 {
                satisfySafetyStopByDeco(policy: policy, decoOwed: decoBlocked)
                break
            }
            guard !decoBlocked else { break }
            if input.depth <= Self.safetyStopEntryDepth && input.depth > 0.3 {
                safetyStopEntryCounter += 1
                // 이어지는 정지는 의무가 풀린 틱의 판정이다 — 그 틱에 시작하지 않은 정지는 보통 정지다.
                let continues = decoJustCleared && clearsAtShallowStop
                // 진입 히스테리시스는 6 m 경계의 흔들림을 거른다. 감압 정지에서 이어지는 정지는 다이버가 이미
                // 그 수심에 서 있으므로 의무가 풀린 틱에 바로 센다.
                let requiredTicks = continues ? 1 : Self.safetyStopEntryHysteresis
                if safetyStopEntryCounter >= requiredTicks {
                    safetyStop.phase = .counting(startSeconds)
                    safetyStop.continuesFromDecoStop = continues
                    safetyStop.countingStartTime = Date()
                    safetyStop.countingStartRemaining = startSeconds
                    safetyStopEntryCounter = 0
                    if continues && input.depth >= safetyStop.zoneLowerBound && input.depth <= Self.safetyStopDepthMax {
                        // 감압 카드가 내려간 자리에 정지 카드가 바로 이어져야 한다 — 2틱을 기다리면 예정값이 사이에 낀다.
                        safetyStop.showOverlay = true
                        safetyStop.overlayEntryCounter = 0
                    }
                    hapticQueue.append(HapticEvent(
                        alarmType: .safetyStop,
                        level: .info,
                        pattern: .single
                    ))
                }
            } else {
                safetyStopEntryCounter = 0
            }

        case .counting(let remaining):
            guard !decoBlocked else {
                // 감압 의무가 생기면 카운트다운을 멈춘다. 유예 시계도 함께 세운다 — 세우지 않으면 의무가 풀린 직후
                // 6 m를 잠깐 넘는 것만으로 30초 유예 없이 정지가 처음으로 돌아간다.
                safetyStop.phase = .paused(remaining)
                safetyStop.countingStartTime = nil
                safetyStop.showOverlay = false
                safetyStop.gracePauseTime = Date()
                break
            }

            if input.depth >= zoneMin && input.depth <= Self.safetyStopDepthMax {
                // ── 유효 구간 — 카운트다운 ──
                safetyStopExitCounter = 0

                // 이 틱이 줄일 잔여 시간. 아래 유예 초과 분기가 이 값을 처음 값으로 되돌린다 —
                // phase에 직접 대입하면 바로 아래의 1초 차감이 옛 잔여로 덮어써 리셋이 사라진다.
                var effectiveRemaining = remaining

                if let pauseTime = safetyStop.gracePauseTime {
                    let elapsed = Date().timeIntervalSince(pauseTime)
                    if elapsed > 30 {
                        // 30초를 넘겨 구간을 떠나 있었다 → 정지를 처음부터 다시 센다.
                        effectiveRemaining = startSeconds
                        safetyStop.phase = .counting(startSeconds)
                        safetyStop.countingStartTime = Date()
                        safetyStop.countingStartRemaining = startSeconds
                        hapticQueue.append(HapticEvent(
                            alarmType: .safetyStop,
                            level: .warning,
                            pattern: .double
                        ))
                    } else {
                        // 30초 안에 돌아왔다 → 이어서 센다.
                        safetyStop.countingStartTime = Date()
                        safetyStop.countingStartRemaining = remaining
                    }
                    safetyStop.gracePauseTime = nil
                }

                // 너무 얕아 멈췄다 돌아온 경우 앵커가 비어 있다 — 지금의 잔여로 다시 건다.
                if safetyStop.countingStartTime == nil {
                    safetyStop.countingStartTime = Date()
                    safetyStop.countingStartRemaining = effectiveRemaining
                }

                // 수심이 유효 구간 안임을 실제로 관측한 틱에만 1초를 뺀다. 관측하지 못한 시간(중단·몰아 처리된 갭)은
                // 정지로 인정하지 않는다 — 그만큼 정지가 길어지는 쪽이 보수적이다.
                let newRemaining = effectiveRemaining - 1
                if newRemaining <= 0 {
                    safetyStop.phase = .completed
                    safetyStop.didCompleteThisDive = true
                    safetyStop.showCompleteBanner = true
                    safetyStop.showOverlay = true  // 완료 배너 표시를 위해 오버레이 유지
                    hapticQueue.append(HapticEvent(
                        alarmType: .safetyStop,
                        level: .info,
                        pattern: .strong
                    ))
                } else {
                    safetyStop.phase = .counting(newRemaining)
                }
            } else {
                // ── 구간 이탈 ──
                if input.depth < zoneMin && input.depth > 0.5 {
                    // 너무 얕다: 카운트다운을 멈추고 잔여는 그대로 둔다.
                    safetyStop.countingStartTime = nil
                    // 진행 중이던 정지에서만, 1.0 m 이상에서만, 30초에 한 번 주의 햅틱을 낸다.
                    // 발화 시각은 dedup 패스가 기록한다 — 여기서 먼저 기록하면 dedup이 3초 debounce로 그 햅틱을 삼킨다.
                    // 1.0 m 미만은 수면 가드가 dedup 기록을 매 틱 지우므로 매초 울리게 된다.
                    if remaining > 0 && remaining < safetyStop.totalSeconds && input.depth >= DiveThresholds.alarmMinDepth {
                        let dedupKey = "\(AlarmType.safetyStop.rawValue)_\(AlarmLevel.caution.rawValue)"
                        let lastFire = lastHapticFireTimes[dedupKey]
                        if lastFire == nil || clock().timeIntervalSince(lastFire!) >= 30 {   // dedup이 기록한 시계와 같은 시계
                            hapticQueue.append(HapticEvent(
                                alarmType: .safetyStop,
                                level: .caution,
                                pattern: .single
                            ))
                        }
                    }
                } else if input.depth > Self.safetyStopDepthMax {
                    // 6 m 초과: 히스테리시스 뒤 일시정지하고 30초 유예를 시작한다.
                    safetyStopExitCounter += 1
                    if safetyStopExitCounter >= Self.safetyStopExitHysteresis {
                        safetyStop.phase = .paused(remaining)
                        safetyStop.countingStartTime = nil
                        safetyStop.gracePauseTime = Date()
                        safetyStopExitCounter = 0
                        safetyStop.showOverlay = false
                        hapticQueue.append(HapticEvent(
                            alarmType: .safetyStop,
                            level: .caution,
                            pattern: .single
                        ))
                    }
                }
            }

        case .paused(let remaining):
            guard !decoBlocked else { break }
            if input.depth >= zoneMin && input.depth <= Self.safetyStopDepthMax {
                // 구간 재진입 — 유예를 넘겼는지는 counting 분기가 판정한다.
                safetyStopEntryCounter += 1
                if safetyStopEntryCounter >= Self.safetyStopEntryHysteresis {
                    safetyStop.phase = .counting(remaining)
                    safetyStop.countingStartTime = Date()
                    safetyStop.countingStartRemaining = remaining
                    safetyStopEntryCounter = 0
                }
            } else {
                safetyStopEntryCounter = 0

                // 6 m보다 깊은 곳에 30초 유예를 넘겨 머물면 정지를 처음으로 되돌린다.
                // 유예 안에 구간으로 돌아오면 복귀 배너가 약속한 대로 잔여 시간에서 이어 센다.
                if input.depth > Self.safetyStopEntryDepth {
                    let pausedAt = safetyStop.gracePauseTime ?? .distantPast
                    if Date().timeIntervalSince(pausedAt) >= 30 {
                        returnStartedSafetyStopToPending()
                        safetyStop.gracePauseTime = nil
                        hapticQueue.append(HapticEvent(
                            alarmType: .safetyStop,
                            level: .warning,
                            pattern: .double
                        ))
                    }
                }
            }

        case .completed:
            // 완료 뒤 6 m를 넘는 재하강은 정지를 다시 요구한다. 감압 정지가 채운 정지는 여기서 되돌리지 않는다 —
            // 6 m 감압 정지 구간의 흔들림이 매번 정지를 되살린다. 그 정지는 10 m를 넘는 재하강에서만 되돌린다.
            if input.depth > DiveThresholds.safetyStopEntryDepth && !safetyStop.satisfiedByDeco {
                returnStartedSafetyStopToPending()
                safetyStop.showCompleteBanner = false
                safetyStop.showOverlay = false
                safetyStop.gracePauseTime = nil
                safetyStop.countingStartTime = nil
                safetyStop.countingStartRemaining = 0
                safetyStopEntryCounter = 0
                safetyStopExitCounter = 0
                hapticQueue.append(HapticEvent(
                    alarmType: .safetyStop,
                    level: .warning,
                    pattern: .double
                ))
            }
        }

        // ── 안전정지 오버레이 ──
        // 켬: 정지가 필요하고 끝나지 않았고 감압 의무가 없고 유효 구간에 2틱 연속 있을 때.
        // 끔: 유효 구간을 벗어나거나 감압 의무가 생기면 바로.
        if safetyStop.isRequired && !safetyStop.isCompleted && !decoBlocked {
            let overlayZoneMin = safetyStop.zoneLowerBound
            let inStopZone = input.depth >= overlayZoneMin && input.depth <= Self.safetyStopDepthMax

            if !safetyStop.showOverlay {
                if inStopZone {
                    safetyStop.overlayEntryCounter += 1
                    if safetyStop.overlayEntryCounter >= 2 {
                        safetyStop.showOverlay = true
                        safetyStop.overlayEntryCounter = 0
                    }
                } else {
                    safetyStop.overlayEntryCounter = 0
                }
            } else {
                if !inStopZone {
                    safetyStop.showOverlay = false
                    safetyStop.overlayEntryCounter = 0
                }
            }
        } else if safetyStop.isCompleted {
            // 완료 배너가 떠 있는 동안만 오버레이를 유지한다.
            if safetyStop.showOverlay && !safetyStop.showCompleteBanner {
                safetyStop.showOverlay = false
            }
            safetyStop.overlayEntryCounter = 0
        } else {
            if safetyStop.showOverlay && !safetyStop.showCompleteBanner {
                safetyStop.showOverlay = false
            }
            safetyStop.overlayEntryCounter = 0
        }

        // 감압 정지가 채운 정지는 의무가 물속에서 풀리는 틱에 로그의 '완료'가 된다.
        if safetyStop.satisfiedByDeco && safetyStop.phase == .completed && !safetyStop.didCompleteThisDive
            && SafetyStopAfterDecoRule.creditedStopLogsComplete(decoOwed: decoBlocked, decoJustCleared: decoJustCleared,
                                                                phaseIsDiving: input.phase == .diving, depth: input.depth) {
            safetyStop.didCompleteThisDive = true
        }

        // 감압 의무가 풀렸는데 남은 정지가 없으면 그 순간을 알리는 손목 신호가 하나도 없다 — 그때만 한 번 알린다.
        if SafetyStopAfterDecoRule.decoClearedCueFires(
            decoJustCleared: decoJustCleared,
            phaseIsDiving: input.phase == .diving,
            depth: input.depth,
            stopOutstanding: safetyStop.isRequired && !safetyStop.isCompleted) {
            hapticQueue.append(HapticEvent(alarmType: .deco, level: .info, pattern: .strong))
        }
    }

    // 시작한 정지(멈춤·완료)를 대기로 되돌린다. 다시 시작하는 정지는 보통 정지다(이어지는 정지는 의무가 풀린 틱에만 정한다) —
    // 대기 중에도 그 모양(5 m, 3.0~6.0 m)을 말해야 예정 수심과 실제로 세는 정지가 어긋나지 않는다.
    private func returnStartedSafetyStopToPending() {
        safetyStop.phase = .pending
        safetyStop.continuesFromDecoStop = false
    }

    // 감압 정지가 안전정지를 채운 상태로 옮긴다 — 카운트다운·완료 배너·진동 없이.
    // 시간 인정 정책은 '완료'로 남기고, 대체 정책은 정지를 요구하지 않은 것으로 남긴다.
    // 의무가 남아 있으면 로그의 완료(didCompleteThisDive)는 아직 세우지 않는다 — updateSafetyStop이 의무가 물속에서 풀리는 틱에 세운다.
    private func satisfySafetyStopByDeco(policy: SafetyStopAfterDecoPolicy, decoOwed: Bool) {
        safetyStop.satisfiedByDeco = true
        safetyStop.continuesFromDecoStop = false
        safetyStop.showOverlay = false
        safetyStop.showCompleteBanner = false
        safetyStop.overlayEntryCounter = 0
        safetyStop.gracePauseTime = nil
        safetyStop.countingStartTime = nil
        safetyStop.countingStartRemaining = 0
        safetyStopEntryCounter = 0
        safetyStopExitCounter = 0
        if policy == .creditShallowDecoTime {
            safetyStop.phase = .completed
            if !decoOwed { safetyStop.didCompleteThisDive = true }
        } else {
            safetyStop.phase = .inactive
        }
    }

    // 10 m를 넘는 재하강: 감압 정지로 얻은 인정 시간을 지우고, 감압 정지가 채웠던 정지를 다시 요구한다.
    // 지우지 않으면 깊은 구간을 새로 다녀온 다이버가 앞선 감압 정지 시간으로 정지를 면제받는다.
    private func clearDecoCreditOnRedescent() {
        let wasSatisfiedByDeco = safetyStop.satisfiedByDeco
        safetyStop.shallowDecoSeconds = 0
        safetyStop.shallowStopBandSeconds = 0
        safetyStop.continuesFromDecoStop = false
        safetyStop.satisfiedByDeco = false
        if wasSatisfiedByDeco && safetyStop.phase == .completed {
            safetyStop.phase = .pending
            safetyStop.showCompleteBanner = false
            safetyStop.showOverlay = false
        }
    }

    // MARK: - Banner

    private func updateBanner() {
        // v1.1.4 (2026-06 정밀): deco/천장 위반 알람이 활성이면 안전정지 배너가 이를 가리지 않는다.
        //   감압 의무가 안전정지 카운팅 중 발생하면 안전정지가 .paused가 되어 isActive=true가 되는데,
        //   기존엔 아래 안전정지 배너 블록이 먼저 return해 'DECO 필요/천장 위반' 배너가 표시되지 않았다
        //   (햅틱은 울리지만 시각 배너는 안전정지 문구). deco 알람 활성 시 안전정지 배너를 건너뛰고
        //   topPriorityAlarm 블록으로 떨어뜨려 deco/천장 배너가 항상 보이게 한다.
        // v1.1.4 (2026-07, 실사용 감사 HIGH): 위 deco 한정 예외를 '모든 warning+ 알람'으로 확장.
        //   안전정지 .counting/.paused 그리고 특히 .completed(재하강 6m 초과 전까지 다이브 끝까지 유지)가
        //   topPriorityAlarm보다 먼저 return해, 안전정지 완료 후 최종 상승(통계적으로 가장 위험한 구간)에서
        //   급상승 CRITICAL 등 비-deco 알람이 모든 시각 채널(배너 레벨→원인칩/수심색/AOD)에서 가려졌다
        //   (햅틱만 동작). deco 룰은 전부 warning/critical이므로 이 조건은 기존 예외의 엄격한 상위집합
        //   — 절대 덜 보수적이지 않다. (배너 우선순위 로직만 변경, 불가침 레이아웃 무변경.)
        // v2.2 (cns 레인, 오너 결정 2026-09-27 §3): CNS는 이 판정에 들어가지 않는다. CNS 100 %는 다이브 끝까지 걸려 있으므로,
        //   넣으면 그 뒤 안전정지 배너(클래식에서 정지 일시중지 때 유일한 지시 'RETURN TO 5M')가 다이브 끝까지 눌린다 —
        //   80 %가 warning이던 때 리뷰가 찾은 바로 그 결함(c)이다. 정지 중에는 정지 배너가 이기고, CNS 100 %는 칩
        //   (AlarmCauseChipPolicy.Kind.cnsCritical — 클래식도)과 가스 페이지의 빨간 값으로 남는다. 정지가 끝나면 아래
        //   '완료' 배너는 CNS 100 %에게 자리를 내준다(그 배너는 재하강 전까지 다이브 끝까지 남기 때문이다).
        let hasUrgentAlarm = activeAlarms.contains { $0.level >= .warning && $0.type != .cns }
        let cnsCriticalActive = activeAlarms.contains { $0.type == .cns && $0.level == .critical }

        // 안전정지 배너
        if safetyStop.isActive && !hasUrgentAlarm {
            let msg: String
            switch safetyStop.phase {
            case .counting(let s):
                let min = s / 60
                let sec = s % 60
                msg = String(format: "alarm.safety_stop_fmt".localized, min, sec)
            case .paused(let s):
                let min = s / 60
                let sec = s % 60
                // 복귀 수심은 그 정지의 표시 수심을 사용자 단위로 말한다("5M" / "16FT").
                // 감압 정지에서 이어진 정지에 5 m를 말하면 3 m 정지에 있던 다이버를 더 깊이 보낸다.
                msg = String(format: "alarm.safety_stop_return_fmt".localized,
                             AlarmDepthText.token(meters: safetyStop.nominalDepth,
                                                  unit: WatchSettingsManager.shared.settings.depthUnit),
                             min, sec)
            default:
                msg = ""
            }
            if !msg.isEmpty {
                let actualLevel: AlarmLevel
                switch safetyStop.phase {
                case .paused: actualLevel = .warning
                case .counting(let s) where s <= 30: actualLevel = .caution
                default: actualLevel = .info
                }
                bannerState = AlarmBannerState(level: actualLevel, message: msg, isFlashing: false)
                return
            }
        }

        // 완료 시 일시적 배너 (별도 타이머 필요 시 외부에서 처리)
        // v1.1.4 (2026-07, 실사용 감사 HIGH): warning+ 알람 활성 시 이 분기도 건너뛴다 — .completed는
        //   재하강(>6m) 전까지 다이브 끝까지 유지되므로, 예외 없이는 최종 상승 내내 info 배너가
        //   CRITICAL을 눌러 화면 전 채널에서 경고가 사라졌다(under-warn 불변식 위반).
        // 감압 정지가 채운 정지는 완료 배너를 띄우지 않는다 — 다이버가 본 적 없는 카운트다운의 '완료'가 된다.
        if safetyStop.isCompleted && !safetyStop.satisfiedByDeco && !hasUrgentAlarm && !cnsCriticalActive {
            bannerState = AlarmBannerState(
                level: .info,
                message: "alarm.safety_stop_complete".localized,
                isFlashing: false
            )
            return
        }

        // 가장 높은 레벨(+우선순위)의 알람을 배너로
        if let topAlarm = topPriorityAlarm {
            // v3.3: 사용자가 이미 acknowledge한 알람이면 flash 억제
            let isAcknowledged = (acknowledgedAlarmId == topAlarm.id)
            bannerState = AlarmBannerState(
                level: topAlarm.level,
                message: topAlarm.message,
                // v2.2 (cns 레인, 오너 결정 2026-09-27 §3): CNS 100 %는 **깜빡이지 않는 빨강**이다. 다이브 끝까지 남는 상태가
                //   끝까지 깜빡이면 화면을 계속 경보로 덮는 셈이고, 뒤에 새로 뜬 치명(PPO₂·천장·급상승)의 깜빡임이 구분되지 않는다.
                isFlashing: (topAlarm.level == .critical) && !isAcknowledged && !Self.isSteadyCritical(topAlarm),
                acknowledgedAlarmId: isAcknowledged ? topAlarm.id : nil
            )
        } else {
            bannerState = .idle
            // 현재 알람이 사라지면 acknowledge 상태도 초기화
            acknowledgedAlarmId = nil
        }
    }

    /// v2.2 (cns 레인, 오너 결정 2026-09-27 §3): PPO₂ 치명 임계 — 사용자 설정 ppO2Deco(1.50·1.60)이되 **CNS 모델 상한(1.6 bar)을
    ///   넘지 않는다.** 1.6 bar를 넘는 ppO₂는 설정과 무관하게 항상 치명이다. 설정이 유한하지 않거나 0 이하면 1.6.
    static func ppO2CriticalLimit(setting: Double) -> Double {
        let ceiling = OxygenToxicity.cnsTableUpperBoundBar
        guard setting.isFinite, setting > 0, setting < ceiling else { return ceiling }
        return setting
    }

    /// v2.2 (cns 레인): 깜빡이지 않는 치명 — 다이브 끝까지 남는 CNS 100 %.
    static func isSteadyCritical(_ alarm: ActiveAlarm) -> Bool {
        alarm.type == .cns && alarm.level == .critical
    }

    /// v3.3: 사용자가 현재 알람을 인지했음을 표시
    /// 효과:
    ///   - 배너 깜빡임(isFlashing) 중단
    ///   - 반복 햅틱 억제
    ///   - 알람 자체는 유지 (물리적 조건 해제 전까지 배너 표시 지속)
    /// 새 알람이 발생하면 자동으로 초기화됨
    func acknowledgeCurrentAlarm() {
        guard let topAlarm = topPriorityAlarm else { return }
        acknowledgedAlarmId = topAlarm.id
        acknowledgedAt = Date()   // v1.1.4: 임시 억제 시작 — criticalReAlertInterval 후 재알림
        // 배너 즉시 갱신 (다음 tick까지 기다리지 않음)
        bannerState = AlarmBannerState(
            level: topAlarm.level,
            message: topAlarm.message,
            isFlashing: false,
            acknowledgedAlarmId: topAlarm.id
        )
    }

    // MARK: - Alarm List Management

    private func addAlarm(_ alarm: ActiveAlarm) {
        if !activeAlarms.contains(where: { $0.id == alarm.id }) {
            activeAlarms.append(alarm)
        }
    }

    private func removeAlarm(_ id: String) {
        activeAlarms.removeAll { $0.id == id }
        // v3.4 R1: acknowledge한 알람이 해제되면 acknowledge 상태도 초기화
        // → 같은 ID로 재발화 시 새 알람으로 인식되어 깜빡임/햅틱 정상 작동
        if acknowledgedAlarmId == id {
            acknowledgedAlarmId = nil
        }
    }

    private func clearAll() {
        // v2.2 (cns 레인, 오너 결정 2026-09-27 §3): CNS 100 %는 **다이브 끝까지** 치명이다 — 래치가 있으면 그 알람만은 지우지 않는다.
        //   종전에는 수면 게이트(1 m 미만·surfacing·다이브 전 3초)가 매 틱 여기서 지워, 쿨다운(120 s) 뒤 재하강해야 다시 떴다.
        //   다른 모든 알람의 수면 소거(진동 0회 설계)는 그대로다.
        let keep: String? = cnsCriticalLatched ? Self.ruleKey(.cns, .critical) : nil
        for key in trackers.keys where key != keep {
            guard var tracker = trackers[key] else { continue }
            if tracker.isActive {
                tracker.isActive = false
                tracker.deactivatedAt = clock()
                tracker.sustainCounter = 0
                tracker.hapticFired = false
            }
            trackers[key] = tracker
        }
        activeAlarms.removeAll { $0.id != keep }
        sensorDelayEpisodeEscalated = false
        // v2.0 (2026-09, 전체 감사): **여기서 lastHapticFireTimes를 지우지 않는다.**
        //   clearAll()은 phase != .diving / !isDiving / 수면 근처 조기반환에서 **매 틱** 호출된다.
        //   그때마다 발화 기록을 비우면 30초 cadence와 3초 debounce가 기억을 잃어, 같은 경로에서
        //   updateSafetyStop이 넣는 '너무 얕음' 경고가 lastFire == nil을 매 틱 만족해 1 Hz로 진동했다
        //   (v2.2의 '수면 0~1m 진동 0회' 설계와 정면으로 어긋난다).
        //   다이브 단위 초기화는 reset()이 이미 담당한다(같은 파일의 reset()에서 removeAll).
        // v3.4 R1: 모든 알람 해제 시 acknowledge도 초기화
        acknowledgedAlarmId = nil
    }

    // MARK: - Rule Key

    private static func ruleKey(_ type: AlarmType, _ level: AlarmLevel) -> String {
        "\(type.rawValue)_\(level.rawValue)"
    }

    // MARK: - Rule Definitions

    private static func buildRules() -> [AlarmRule] {
        var rules: [AlarmRule] = []

        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        // ASCENT RATE (ascentRate는 m/min, 음수 = 상승)
        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

        // v1.1.5 (2026-07, 실기기 풀테스트 피드백): 상승속도 경고 표준화 + 스파이크 필터.
        //   기존 7/9/12 m/min는 업계 표준(Shearwater·Garmin·Suunto ≈ 9~10 m/min)보다 이르고,
        //   알람용 raw 1초 차분 신호 + sustain 2초라 얕은 물의 순간 상하 진동에 과민 → 오경고 다발.
        //   실측 로그(15분 세션): 상승속도 중앙값 1.1 m/min인데 순간 p90 9.7 m/min, 전체의 ~10.5%가 9 초과.
        //   → 임계값을 9/12/15로 상향(표준화)하고 caution/warning sustain을 3초로 늘려(연속 3초 초과해야 발동)
        //     흩어진 스파이크를 필터링. critical(15+)은 sustain 2초로 응답성 유지(진짜 급상승은 여전히 즉시 경고).
        //   ⚠️ 얕은 수심(<Nm) 상승 억제는 도입하지 않음 — 마지막 상승 구간의 기압외상(barotrauma) 보호 유지(안전 우선).

        // CAUTION: 9~12 m/min 상승 (표준 상한 근처 진입 주의)
        rules.append(AlarmRule(
            type: .ascentRate,
            level: .caution,
            triggerCondition: { input in
                let rate = -input.ascentRate  // 양수로 변환 (상승 속도)
                // v1.1.6 (안전 수정): 상한 없는 하한 트리거. 이전엔 밴드가 상호배타(9≤r<12)라
                //   1Hz rate가 경계(12/15)를 오가면 인접 밴드가 서로의 sustain 카운터를 0으로 리셋해
                //   ~12/15 m/min 지속 상승에서도 어떤 밴드도 sustain 도달 못 해 무음(치명적 false negative)이었다.
                //   하한만 두면 하위 밴드가 항상 floor로 누적 → 최소 CAUTION/WARNING 보장. 상위 레벨은
                //   topPriorityAlarm/applyHapticDeduplication이 단일 최고로 collapse해 중복 햅틱 없음.
                return rate >= DiveThresholds.ascentAlarmCautionMpm
            },
            clearCondition: { input in
                let rate = -input.ascentRate
                return rate < 7.5  // 히스테리시스: 7.5 이하로 떨어질 때만 해제 (상위 레벨 전이 시 유지)
            },
            sustainSeconds: 3,     // v1.1.5: 2→3초 — 흩어진 순간 스파이크 필터
            hysteresisMargin: 1.5,
            cooldownSeconds: 8,
            message: "alarm.ascent_caution".localized,
            hapticPattern: .single
        ))

        // WARNING: 12~15 m/min 상승
        rules.append(AlarmRule(
            type: .ascentRate,
            level: .warning,
            triggerCondition: { input in
                let rate = -input.ascentRate
                return rate >= DiveThresholds.ascentAlarmWarningMpm   // v1.1.6: 상한 제거(하위 밴드 floor 누적 보장) — CAUTION 규칙 주석 참조
            },
            clearCondition: { input in
                let rate = -input.ascentRate
                return rate < 10.0  // 히스테리시스: 10 이하로 떨어질 때만 해제
            },
            sustainSeconds: 3,     // v1.1.5: 2→3초
            hysteresisMargin: 2.0,
            cooldownSeconds: 8,
            message: "alarm.ascent_warning".localized,
            hapticPattern: .double
        ))

        // CRITICAL: 15+ m/min 상승 (급상승 — 즉시성 유지)
        rules.append(AlarmRule(
            type: .ascentRate,
            level: .critical,
            triggerCondition: { input in
                let rate = -input.ascentRate
                return rate >= DiveThresholds.ascentAlarmCriticalMpm
            },
            clearCondition: { input in
                let rate = -input.ascentRate
                return rate < DiveThresholds.ascentAlarmCriticalClearMpm  // 히스테리시스: 2.5m 마진
            },
            sustainSeconds: 2,    // v1.1.5: 1→2초 — 단발 센서 스파이크 방지, 여전히 빠른 응답
            hysteresisMargin: 2.5,
            cooldownSeconds: 5,
            message: "alarm.ascent_critical".localized,
            hapticPattern: .repeated
        ))

        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        // NDL (No-Decompression Limit)
        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

        // CAUTION: NDL이 사용자 조기경고 임계(max(5, decoTimeRemaining)) 이하
        // v1.1.4 (2026-07, 실사용 감사 HIGH): 상한을 고정 5분 → max(5, 사용자 설정)으로 확장.
        //   iPhone 알람 설정 'Deco Time Remaining'(기본 10분)이 죽은 컨트롤이었다 — 사용자가 15분으로
        //   설정해도 첫 경고는 하드코딩 5분에야 도착해, 여유 있는 상승 시작 계획이 조용히 무시됐다.
        //   max(5,·)이므로 오늘 기본 대비 절대 좁아지지 않는다(하한 보장). 같은 룰을 확장(신규 룰 아님)
        //   — 같은 type+level 트래커 키 충돌 없음.
        rules.append(AlarmRule(
            type: .ndl,
            level: .caution,
            triggerCondition: { input in
                input.ndl <= max(5, input.ndlEarlyWarningMinutes) && input.ndl > 3 && !input.decoRequired
            },
            clearCondition: { input in
                // 히스테리시스: 임계+2분 이상 회복 (기존 5→7과 동일 폭)
                input.ndl > max(7, input.ndlEarlyWarningMinutes + 2) || input.decoRequired
            },
            sustainSeconds: 3,
            hysteresisMargin: 2.0,
            cooldownSeconds: 30,
            message: "alarm.ndl_low".localized,
            hapticPattern: .single
        ))

        // WARNING: NDL 3분 이하
        rules.append(AlarmRule(
            type: .ndl,
            level: .warning,
            triggerCondition: { input in
                input.ndl <= 3 && input.ndl > 1 && !input.decoRequired
            },
            clearCondition: { input in
                input.ndl > 5 || input.decoRequired  // 히스테리시스: 5분 이상 회복
            },
            sustainSeconds: 2,
            hysteresisMargin: 2.0,
            cooldownSeconds: 15,
            message: "alarm.ndl_critical_msg".localized,
            hapticPattern: .double
        ))

        // CRITICAL: NDL 1분 이하 또는 0
        // v4.0.8 (audit fix A2): clear 조건 ndl > 3 → ndl > 2.
        //   기존: NDL 0→1 alarm 활성, ndl 3 회복 시 clear → 다시 ndl 1로 떨어져도 cooldown 10s 동안 무알람.
        //   수정: ndl > 2 로 좁혀 alarm 활성 구간을 deco 진입 직전까지 더 가깝게 유지.
        rules.append(AlarmRule(
            type: .ndl,
            level: .critical,
            triggerCondition: { input in
                input.ndl <= 1 && !input.decoRequired
            },
            clearCondition: { input in
                input.ndl > 2 || input.decoRequired
            },
            sustainSeconds: 1,
            hysteresisMargin: 1.0,
            cooldownSeconds: 10,
            message: "alarm.ndl_zero".localized,
            hapticPattern: .repeated
        ))

        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        // NDL PREDICTIVE (3분 후 예측 NDL Collapse Warning)
        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

        // INFO: 3분 후 NDL이 5분 이하로 진입 예상 (현재 NDL은 아직 안전)
        rules.append(AlarmRule(
            type: .ndl,
            level: .info,
            triggerCondition: { input in
                input.predictedNDL3min >= 0 &&     // 예측값 유효 (-1이 아님)
                input.predictedNDL3min <= 5 &&     // 3분 후 5분 이하
                input.ndl > 5 &&                    // 현재 NDL은 아직 5분 초과 (안전)
                !input.decoRequired
            },
            clearCondition: { input in
                input.predictedNDL3min > 7 ||      // 히스테리시스: 예측 NDL 7분 이상 회복
                input.ndl <= 5 ||                    // 현재 NDL이 이미 5분 이하 (상위 알람 담당)
                input.decoRequired
            },
            sustainSeconds: 5,                      // 5초 지속 시 활성화 (일시적 깜빡임 방지)
            hysteresisMargin: 2.0,
            cooldownSeconds: 60,                    // 60초 쿨다운 (반복 경고 방지)
            message: "alarm.ndl_dropping".localized,
            hapticPattern: .single
        ))

        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        // DECO (Decompression)
        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

        // WARNING: ceiling 발생 (감압 진입)
        rules.append(AlarmRule(
            type: .deco,
            level: .warning,
            triggerCondition: { input in
                input.decoRequired && input.ceiling > 0
            },
            // v1.1.7 (2026-09 감사): clear 조건이 `!decoRequired && ceiling <= 0`이라 두 항을 모두 요구했다.
            //   decoRequired는 gfHigh 표면 천장 > 0.1m로 판정하므로, 의무가 풀린 직후에도 표시 천장은
            //   0.05m 같은 양수로 남을 수 있어 `ceiling <= 0`이 성립하지 않았다. 그 결과 감압이 실제로
            //   해소된 뒤에도 '감압 필요' 경고 배너가 최종 상승·안전정지 내내 사라지지 않았다.
            //   트리거가 `decoRequired && ceiling > 0`이므로 clear는 그 부정(OR)이 맞다.
            clearCondition: { input in
                !input.decoRequired || input.ceiling <= 0
            },
            sustainSeconds: 3,
            hysteresisMargin: 0.0,
            cooldownSeconds: 60,
            message: "alarm.deco_required".localized,
            hapticPattern: .double
        ))

        // CRITICAL: ceiling 위반 (ceiling보다 얕은 수심)
        // v4.0.8 (audit fix S1+ceiling): bypassSnapDepth 사용 — surface snap 미적용 Kalman 출력.
        //   기존: input.depth (hysteresis 1초 지연) → input.calcDepth (5초 hold 후 surface snap 가능)
        //   현재: input.bypassSnapDepth — 센서가 일시 0m 부근 stuck돼도 ceiling 알람을 놓치지 않음.
        rules.append(AlarmRule(
            type: .deco,
            level: .critical,
            triggerCondition: { input in
                input.decoRequired && input.ceiling > 0 && input.bypassSnapDepth < input.ceiling
            },
            // v1.1.4 (2026-06 정밀): clear-side 히스테리시스를 clearCondition에 직접 넣고(evaluateRules는
            //   rule.hysteresisMargin을 읽지 않음 — 전 룰 공통 데드필드) 쿨다운을 0으로 둔다.
            //   기존: 정확히 ceiling에서 clear(마진 0) + 10s 쿨다운 → 너울에 천장을 오가면 다음 파도에
            //   다시 천장 위로 떠도 최대 10초간 CRITICAL 재발화가 묵음됐다. 이제 ceiling+0.5m(더 깊이)까지
            //   내려와야 clear되고, 재위반은 sustain 2s 후 즉시 다시 울린다(파도 중에도 알람이 끈적하게 유지).
            clearCondition: { input in
                !input.decoRequired || input.bypassSnapDepth >= input.ceiling + 0.5
            },
            sustainSeconds: 2,
            hysteresisMargin: 0.5,
            cooldownSeconds: 0,
            message: "alarm.ceiling_violation".localized,
            hapticPattern: .repeated
        ))

        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        // PPO₂ (Oxygen Toxicity)
        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

        // WARNING: PPO₂ working 한계 도달 (예: 1.40 bar working / 1.60 bar deco contingency)
        // v4.0.8 (audit fix A3): deco 단계에서는 ppO2DecoLimit 적용 — deco 가스(higher O₂)가
        //   정상 사용되는 구간에서 working 한계(1.40)로 잘못 alarm되는 것 방지.
        // v1.1.7 (2026-09 감사) 철회: 위 전제가 이 앱에 성립하지 않는다. 가스 전환 기능이 없고
        //   (TankConfig는 단일 탱크, 저장소 전체에 gasSwitch/decoGas 경로 0건), 다이버는 전 구간
        //   같은 바텀 가스를 호흡한다. 그런데 감압 진입만으로 한계가 1.40→1.60으로 올라가면,
        //   깊은 곳에서 막 감압에 들어간 바로 그 순간 — 산소 노출이 가장 큰 시점 — 경고가 소거된다.
        //   (EAN32 35m에서 ppO₂ 1.44: 무감압이면 경고, 감압이면 무음.)
        //   → 표시 한계는 항상 working(ppO2Dive)을 쓴다. ppO2Deco 설정은 감압 정지 중(=3~6m,
        //   ppO₂가 이미 낮은 구간) 참고값으로만 남으며 알람 게이트에서는 쓰지 않는다.
        rules.append(AlarmRule(
            type: .ppo2,
            level: .warning,
            triggerCondition: { input in
                input.currentPPO2 >= input.ppO2Limit
            },
            clearCondition: { input in
                input.currentPPO2 < input.ppO2Limit - 0.05  // 0.05 bar 히스테리시스
            },
            sustainSeconds: 2,
            hysteresisMargin: 0.05,
            cooldownSeconds: 30,
            message: "alarm.ppo2_high".localized,
            hapticPattern: .double
        ))

        // CRITICAL: PPO₂ 절대 한계 초과 (경련 위험)
        // v1.1.7 (2026-09 감사): 하드코딩 1.60 → 사용자 설정 ppO2DecoLimit(기본 1.60).
        //   WARNING이 항상 working 한계(ppO2Dive)를 쓰도록 바뀌면서 ppO2Deco가 어느 알람에도
        //   연결되지 않아 '아무 동작도 하지 않는 설정'이 될 뻔했다. 두 설정의 의미를 정리한다 —
        //   ppO2Dive = 작업 한계(경고), ppO2Deco = 절대 한계(치명). 다이브 컴퓨터의 통상 구분이다.
        // v2.2 (cns 레인, 오너 결정 2026-09-27 §3): ppO₂ > 1.6 bar는 CNS 모델 범위 밖이다 — 결정은 'PPO₂ HIGH' 치명을 따로 내라는 것이고,
        //   이 규칙이 바로 그 조건이다(두 번째 알람을 만들지 않는다). 설정(1.50/1.60)이 1.6을 넘는 값으로 들어와도(손상·미래 빌드) 임계는
        //   1.6에서 멈춘다 — ppO2CriticalLimit. 문구는 'ASCEND'를 쓰지 않는다(alarm.ppo2_danger = 'PPO₂ HIGH · REDUCE PPO₂ WHEN SAFE').
        rules.append(AlarmRule(
            type: .ppo2,
            level: .critical,
            triggerCondition: { input in
                input.currentPPO2 >= AlarmEngine.ppO2CriticalLimit(setting: input.ppO2DecoLimit)
            },
            clearCondition: { input in
                input.currentPPO2 < AlarmEngine.ppO2CriticalLimit(setting: input.ppO2DecoLimit) - 0.05  // 0.05 bar 히스테리시스
            },
            sustainSeconds: 1,    // 즉시 반응
            hysteresisMargin: 0.05,
            cooldownSeconds: 10,
            message: "alarm.ppo2_danger".localized,
            hapticPattern: .repeated
        ))

        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        // CNS% (산소 노출 누적) — v2.2 (lane B · cns 레인)
        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        //
        // CNS%는 NOAA 1회 노출 한계에 대한 누적 비율이다(OxygenToxicity). 입력은 DiveCoreEngine이 ppO₂ 알람과 같은
        // ppO₂로 매 틱 적산한 값이고, 다이브 시작 때 잔류(반감기 90분 배출 — 모델링 가정)를 이어받는다.
        // · **80 %는 caution이고, DiveCore의 보수적 사전 경고 임계다**(오너 결정 2026-09-27 §3). 산소 독성이 생기는
        //   생리학적 경계라는 뜻이 아니다 — 문구도 '사전 경고'로 말한다(alarm.cns_warning).
        //   caution인 이유(리뷰 블로커, 2026-09-27): 해제 조건(임계 − 5 %p)은 다이브 중에는 오지 않으므로(CNS는 줄지 않는다)
        //   warning이면 그 뒤 다이브 끝까지 warning 이상을 보는 모든 표면이 CNS에 묶였다 — (a) AlarmCauseChipPolicy의 engineAlarm
        //   칸이 SENSOR DELAY·배터리·aux 칩을 끝까지 가렸고, (b) 수심 숫자(alarmLevelRaw)가 끝까지 주황이었고, (c) updateBanner의
        //   hasUrgentAlarm이 안전정지 배너를 끝까지 눌렀다. 시각은 칩의 가장 낮은 칸(Kind.cnsCaution)과 가스 페이지의 주황 값이 맡는다.
        //   햅틱(`.double` 한 번)은 사용자 설정으로 끌 수 있다(AlarmInput.cnsCautionAlertEnabled → activationHapticAllowed).
        // · **100 %는 다이브 끝까지 치명이다**(오너 결정 §3). 해제 조건이 없고(clearCondition 거짓), 수면 게이트의 clearAll()도
        //   래치(cnsCriticalLatched)가 있으면 이 알람을 지우지 않는다 — '잠깐 떴다 사라지는 경고'가 아니다. 배너는 깜빡이지 않는
        //   빨강(isSteadyCritical)이고 화면 전체를 덮지 않는다: 수심 숫자·칩('CNS 100%')·가스 페이지의 CNS 값이 빨강으로 남는다.
        //   햅틱은 최초 진입 **즉시**(sustain 1) + 100 % 이상인 동안 **5분마다**(reAlertIntervalSeconds) `.criticalOnce` 버스트 —
        //   매 틱 반복(`.repeated`)이 아니다. 같은 틱에 다른 햅틱이 있으면 한 틱 미룬다(appendReAlertHapticsIfDue) — 새 경고의 첫
        //   햅틱을 빼앗지 않고, 더 높은 위험(PPO₂ 치명 등)은 즉시 따로 울린다. 치명 햅틱을 끄는 설정은 없다.
        //   문구는 'ASCEND'를 쓰지 않는다 — 감압 의무 중 정지를 무시하고 올라가라는 뜻으로 읽힐 수 있다(1차 'CNS 100%',
        //   2차 'REDUCE PPO₂ WHEN SAFE').
        // · 칩 순위는 alarmPriority의 `.cns: -1` — 같은 레벨에서는 언제나 다른 원인 아래(PPO₂ 치명·천장 위반·급상승 치명·센서 상실이
        //   CNS 치명 위다). 레벨 우선이라 CNS 치명은 다른 원인의 **경고**보다는 위다(오너 결정: 칩이 빨강으로 지속).

        // CAUTION: CNS 80 % 이상 — DiveCore의 보수적 사전 경고
        rules.append(AlarmRule(
            type: .cns,
            level: .caution,
            triggerCondition: { input in
                input.cnsPercent >= OxygenToxicity.cnsCautionPercent
            },
            clearCondition: { input in
                input.cnsPercent < OxygenToxicity.cnsCautionPercent - 5
            },
            sustainSeconds: 2,
            hysteresisMargin: 5,
            cooldownSeconds: 120,
            message: "alarm.cns_warning".localized,
            hapticPattern: .double
        ))

        // CRITICAL: CNS 100 % 이상 — NOAA 1회 노출 한계에 도달. 다이브 끝까지 해제하지 않는다.
        rules.append(AlarmRule(
            type: .cns,
            level: .critical,
            triggerCondition: { input in
                input.cnsPercent >= OxygenToxicity.cnsCriticalPercent
            },
            clearCondition: { _ in
                false   // 다이브 중 CNS는 줄지 않는다 — 한 번 닿으면 reset()(다음 다이브)까지 치명이다
            },
            sustainSeconds: 1,    // 최초 진입 즉시(오너 결정) — CNS는 단조 증가라 스파이크 필터가 필요 없다
            hysteresisMargin: 0,
            cooldownSeconds: 0,
            message: "alarm.cns_critical".localized,
            hapticPattern: .criticalOnce,
            reAlertIntervalSeconds: AlarmEngine.cnsCriticalReAlertSeconds
        ))

        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        // DEPTH LIMIT (수심계 40m 하드웨어 한계) — v1.2 (2026-06 실사용 잔여)
        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        //
        // Ultra 수심계는 ~40m까지만 측정(EN13319). 초과 시 보고 수심이 ~40m에 동결된 채
        // deco가 계산되므로(비보수 위험) 한계 접근/도달을 기존 배너+햅틱 채널로 알린다.
        // 트리거는 bypassSnapDepth — ceiling 위반 알람과 동일하게 surface snap/stuck에 면역.
        // deco 입력 보수 마진(v1.2 2026-06 out-of-range: 고정 측정-경계 캡 max(실측+3m, 한계40m+3m)≈43m,
        // 시간성분 없음 — 65m 시간-램프 폐기)은 DiveMainView.sensorLimitLoadDepth()에서 별도 적용(여긴 알림만).
        // ⚠️ CM submersionState(.approaching/.pastMaxDepth)는 shallow 엔타이틀먼트(≈6m)라 사용 불가
        //   — DiveThresholds "Depth Sensor Hardware Limit" 주석 참고.

        // WARNING: 38m 이상 — 수심계 한계 접근
        rules.append(AlarmRule(
            type: .depthLimit,
            level: .warning,
            triggerCondition: { input in
                input.bypassSnapDepth >= DiveThresholds.sensorMaxDepthWarn
            },
            clearCondition: { input in
                input.bypassSnapDepth < DiveThresholds.sensorMaxDepthWarnClear
            },
            sustainSeconds: 3,
            hysteresisMargin: 1.0,
            cooldownSeconds: 60,
            message: "alarm.depth_sensor_limit_near".localized,
            hapticPattern: .double
        ))

        // CRITICAL: 39.5m 이상 — 한계 동결 구간 (표시 수심/NDL이 실제보다 얕을 수 있음 → 상승 권고)
        rules.append(AlarmRule(
            type: .depthLimit,
            level: .critical,
            triggerCondition: { input in
                input.bypassSnapDepth >= DiveThresholds.sensorMaxDepthCapZone
            },
            clearCondition: { input in
                input.bypassSnapDepth < DiveThresholds.sensorMaxDepthCapZoneClear
            },
            sustainSeconds: 2,
            hysteresisMargin: 1.0,
            cooldownSeconds: 30,
            message: "alarm.depth_sensor_limit".localized,
            hapticPattern: .repeated
        ))

        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        // SENSOR
        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        //
        // v4.0.1 (Apr 28) — 센서 차단(Sensor Port Blockage) 다층 방어 정리:
        //
        //   1. SENSOR DELAY (5s 데이터 stale)        — caution 알람, 단발 햅틱(60 s 간격, 배달 주기를 넘긴 에피소드에 한 번 더)
        //   2. SENSOR LOST (unavailable — CM 15 s · HK 30 s) — critical 알람, 첫 틱부터 반복 햅틱
        //   3. sensorLossAutoEndSec (15s 유실+얕은 수심)  — DiveStateEngine 자동 종료
        //   4. sensorLossAbsoluteTimeoutSec (60s)    — DiveStateEngine 절대 강제 종료
        //   5. STUCK-SHALLOW (90s 얕은 수심+속도≈0)  — DiveStateEngine 강제 종료 (값 stuck 케이스)
        //
        // 이 5중 안전망으로 watch 센서 포트가 물리적으로 차단되어도 최대 90초 안에
        // 다이빙이 자동 종료되어 사용자 안전 확보. sensorWaterTemperature와 함께
        // 모니터링하면 post-dive에 문제 추적 가능 (DiveDebugLogger).

        // CAUTION: 센서 데이터 지연
        rules.append(AlarmRule(
            type: .sensor,
            level: .caution,
            triggerCondition: { input in
                input.sensorStatus == .stale
            },
            clearCondition: { input in
                input.sensorStatus == .normal
            },
            sustainSeconds: 3,
            hysteresisMargin: 0.0,
            // 쿨다운 없음 — 배달이 주의를 풀 때마다 10 s를 막으면 20 s 주기에서 칩이 배달 뒤 5~8 s가 아니라 13 s에 서고
            //   8~12 s 주기에서는 격주기로 선다. 진동은 hapticDebounce(60 s)와 에피소드 한 번이 이미 제한한다.
            cooldownSeconds: 0,
            message: "alarm.sensor_delay".localized,
            hapticPattern: .single
        ))

        // CRITICAL: 센서 연결 끊김
        // 유지 1틱 — `.unavailable` 자체가 이미 시계 나이 15 s(CM)·30 s(HK) 지속을 뜻한다(DepthAvailabilityPolicy).
        // 여기에 몇 틱을 더 얹으면 첫 진동이 그만큼 밀린다(30 s → 35 s).
        rules.append(AlarmRule(
            type: .sensor,
            level: .critical,
            triggerCondition: { input in
                input.sensorStatus == .unavailable
            },
            clearCondition: { input in
                input.sensorStatus == .normal || input.sensorStatus == .stale
            },
            sustainSeconds: Self.sensorLostSustainTicks,
            hysteresisMargin: 0.0,
            cooldownSeconds: 15,
            message: "alarm.sensor_lost".localized,
            hapticPattern: .repeated
        ))

        return rules
    }
}
