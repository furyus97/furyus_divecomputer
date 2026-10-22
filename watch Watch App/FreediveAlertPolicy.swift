//
//  FreediveAlertPolicy.swift
//  watch Watch App
//
//  2.2 (2026-09) 프리다이빙 정보 알림 — **언제 울리는가**의 단일 소스(순수 함수, 표 테스트).
//
//  알림 세 가지는 모두 정보성이고 기본 OFF다(FreediveSettings). 진동 + 짧은 배너(FreediveAlertCue)뿐이며
//  모달이 없고, 워터락 중 탭이 필요 없고, 블랙아웃을 감지한다고 주장하지 않는다.
//   (1) 수심 간격: 수심 종목에서 하강 중 N m를 **이번 잠수에서 처음** 지날 때 한 번.
//   (2) 잠수 시간 간격: 수중에 있는 동안 N초마다(모든 종목 — STA/DYN은 수동 타이머가 곧 '수중').
//   (3) 휴식 시간: 수면 휴식 타이머가 설정 시간에 닿으면 휴식마다 한 번.
//   목표 수심 알림은 **기존** `enableTargetAlarm`/`.targetDepthReached`다 — 여기서는 복제하지 않고,
//   같은 깊이의 간격 알림을 흡수(중복 제거)하는 데만 쓴다.
//
//  규칙(테스트가 고정한다):
//   · 간격 표지는 잠수당 한 번씩, **더 깊은 표지만** 울린다(`DiveMarks.depthMark`는 단조 증가).
//     경계에서 수심이 흔들려도 같은 표지가 다시 울리지 않고, 상승 중에는 새 표지가 생길 수 없다(목표 창에서 보류한
//     표지를 턴 뒤에 알리는 것만 예외 — 하강 중에 이미 지난 표지다, 아래 '순서' 규칙).
//     한 tick에 여러 표지를 건너뛰면(센서 따라잡기) 가장 깊은 것 하나만 울린다 — 연타 금지.
//   · 한 tick에 정보 알림은 **최대 하나**. 목표 > 수심 표지 > 시간 표지. 햅틱 두 개가 겹치면 하나의
//     모호한 진동이 된다.
//   · 목표 수심 알림이 울린 tick의 표지, 또는 **목표 알림이 이미 울린 뒤** 목표에서 1 m 이내의 표지는 **소진**한다
//     (목표 알림이 그 통과를 알렸다).
//   · **순서는 미터(canonical)로 정하고, 목표 창(±1 m) 안에서는 목표가 이긴다** (오너 결정 2026-09-27 §5). 표시 단위(m/ft)
//     때문에 어느 알림이 먼저 울리는지가 달라지면 버그다. 설정은 둘 다 미터로 저장되지만 격자가 다르다 — 목표는 피트
//     스테퍼로 고른 100 ft(30.48 m), 간격은 기본값 10 m처럼. 2.2 첫 판은 목표가 아직 안 울렸으면 창 안의 **얕은** 표지를
//     그대로 울려, 같은 깊이를 두고 '30 m' 표지 뒤 1초쯤 '목표 100 ft'가 이어 울렸다(미터·미터면 둘이 한 표지라 목표만
//     울린다 — 단위가 순서를 바꿨다). 이제 창 안의 얕은 표지는 **보류**한다(`DiveMarks.heldDepthMark` — 울리지도 소진하지도
//     않는다): 목표가 울리면 소진되고, 목표에 닿지 않고 돌아서면(표지 수심에서 창만큼 올라오면) 그때 울린다 — 30.2 m에서
//     턴한 다이버도 30 m 통과를 듣는다(2.2 리뷰가 지키려던 것). 목표 창 밖의 표지는 종전대로 지나는 순간 울린다.
//     이 판정에는 표시 단위가 들어오지 않는다 — 입력은 모두 미터다(FreediveAlertCanonicalOrderTests가 m/ft 혼합 표로 고정).
//   · 경고(휴식 부족·잠수 시간 한계·빠른 상승·센서 상실)가 난 tick에는 정보 알림을 **미룬다**(소진하지 않는다) —
//     다음 tick에 울린다. 시간 표지가 수심 표지·목표에 밀린 경우도 미룬다.
//   · 시간 표지가 다른 시간 알림(수심 종목의 잠수 시간 한계, STA 목표 시간)과 2초 이내면 소진한다.
//   · 시간 표지는 실제로 수중일 때만 — 수면 확정(2초 sustain) 중에는 미룬다. 기록될 잠수 시간(수면 도달 시점)을
//     넘는 '잠수 N초' 알림이 수면에서 울리지 않게.
//   · 손상된 설정값: 0 이하·NaN 간격은 꺼짐, 너무 작은 간격은 하한(1 m / 5 s)으로 올린다 — 알림 폭주 방지.
//   · 휴식 알림은 휴식 부족 경고가 켜져 있으면 **권장 휴식보다 먼저 울리지 않는다**(`effectiveRestAlertSec`).
//     2.2 첫 판은 사용자 타이머(기본 2:00)에만 울려, 90초 잠수 뒤(권장 ×2 = 3:00) 60초 먼저 'REST'를 두드렸다 —
//     그 신호를 믿고 내려간 다이버는 곧바로 앱 자신의 휴식 부족 경고를 받는다. 정보 알림이 안전 경고와 반대로
//     말하면 안 된다. 경고를 끈 사용자(CO₂ 테이블 등)는 자기 타이머 그대로다.
//

import Foundation

nonisolated enum FreediveAlertPolicy {

    // MARK: - 상수

    /// 손상된 설정이 알림 폭주를 만들지 않게 하는 하한. UI의 최솟값(3 m / 15 s)보다 낮다.
    static let minDepthIntervalMeters: Double = 1.0
    static let minTimeIntervalSec: Int = 5
    /// 이 거리 안의 수심 표지는 목표 수심 알림에 흡수된다(프리다이브 하강 ≈1 m/s → 약 1초).
    static let targetMergeWindowMeters: Double = 1.0
    /// 이 시간 안의 시간 표지는 다른 시간 알림(잠수 시간 한계·STA 목표)에 흡수된다.
    static let reservedTimeMergeWindowSec: Double = 2.0
    /// 부동소수 경계(9.9999…)가 표지를 한 tick 늦추지 않게 하는 여유.
    private static let epsilon = 1e-6

    // MARK: - 잠수별 상태

    /// 이번 잠수에서 이미 울렸거나 소진된 가장 큰 표지 번호. 잠수 시작마다 `DiveMarks()`로 리셋한다.
    nonisolated struct DiveMarks: Equatable {
        var depthMark: Int = 0
        var timeMark: Int = 0
        /// 2.2 (오너 결정 §5): 목표 창 안에서 목표보다 얕아 **보류한** 표지 번호(0 = 없음). 아직 울리지도 소진되지도 않았다 —
        ///   목표가 울리면 소진되고, 목표에 닿지 않고 돌아서면 울린다. 영속하지 않는다(재개는 `resumed`가 0으로 시작).
        var heldDepthMark: Int = 0

        /// 크래시 재개로 이어 받은 잠수 — 이미 지난 표지는 다시 울리지 않는다(스테일 소음 방지,
        ///   엔진의 targetAlarmFiredThisDive 재개 규칙과 같은 취지).
        static func resumed(maxDepth: Double, elapsed: TimeInterval, config: Config) -> DiveMarks {
            var m = DiveMarks()
            if let interval = config.depthIntervalMeters { m.depthMark = depthMarkIndex(depth: maxDepth, interval: interval) }
            if let interval = config.timeIntervalSec { m.timeMark = timeMarkIndex(elapsed: elapsed, interval: interval) }
            return m
        }
    }

    // MARK: - 설정 스냅샷

    nonisolated struct Config: Equatable {
        /// nil = 꺼짐(또는 수심을 쓰지 않는 경로).
        var depthIntervalMeters: Double?
        /// nil = 꺼짐.
        var timeIntervalSec: Int?
        /// 목표 수심 알림이 켜져 있으면 그 수심 — 표지 흡수 판정용. nil = 목표 알림 꺼짐.
        var targetDepthMeters: Double?
        /// 스스로 울리는 다른 시간 알림의 시각(초).
        var reservedSeconds: [Int]
        /// nil = 휴식 알림 꺼짐.
        var restAlertSec: Int?

        init(depthIntervalMeters: Double? = nil, timeIntervalSec: Int? = nil, targetDepthMeters: Double? = nil,
             reservedSeconds: [Int] = [], restAlertSec: Int? = nil) {
            self.depthIntervalMeters = depthIntervalMeters
            self.timeIntervalSec = timeIntervalSec
            self.targetDepthMeters = targetDepthMeters
            self.reservedSeconds = reservedSeconds
            self.restAlertSec = restAlertSec
        }

        /// 엔진 경로별 스냅샷.
        /// - Parameters:
        ///   - depthPath: 수심 종목(tickDiving) — 수심 표지·목표 흡수·잠수 시간 한계 예약이 의미 있다.
        ///   - staticTarget: STA 수동 경로 — 목표 시간 알림(뷰가 발화)이 켜져 있으면 그 시각을 예약한다.
        init(settings s: FreediveSettings, depthPath: Bool, staticTarget: Bool) {
            depthIntervalMeters = depthPath && s.enableDepthIntervalAlert
                ? FreediveAlertPolicy.sanitizedDepthInterval(s.depthIntervalMeters) : nil
            timeIntervalSec = s.enableDiveTimeAlert
                ? FreediveAlertPolicy.sanitizedTimeInterval(s.diveTimeIntervalSec) : nil
            if depthPath, s.enableTargetAlarm, s.targetDepth.isFinite, s.targetDepth > 0 {
                targetDepthMeters = s.targetDepth
            } else {
                targetDepthMeters = nil
            }
            if depthPath {
                reservedSeconds = [s.maxDiveTime]                     // 잠수 시간 한계는 토글 없이 항상 켜져 있다
            } else if staticTarget, s.enableTargetAlarm {
                reservedSeconds = [s.staTargetTime]
            } else {
                reservedSeconds = []
            }
            restAlertSec = s.enableRestTimeAlert && s.restTimeAlertSec > 0 ? s.restTimeAlertSec : nil
        }
    }

    static func sanitizedDepthInterval(_ meters: Double) -> Double? {
        guard meters.isFinite, meters > 0 else { return nil }
        return max(minDepthIntervalMeters, meters)
    }

    static func sanitizedTimeInterval(_ seconds: Int) -> Int? {
        guard seconds > 0 else { return nil }
        return max(minTimeIntervalSec, seconds)
    }

    // MARK: - 표지 번호

    static func depthMarkIndex(depth: Double, interval: Double) -> Int {
        guard depth.isFinite, depth > 0, interval > 0 else { return 0 }
        return Int(((depth + epsilon) / interval).rounded(.down))
    }

    static func timeMarkIndex(elapsed: TimeInterval, interval: Int) -> Int {
        guard elapsed.isFinite, elapsed > 0, interval > 0 else { return 0 }
        return Int(((elapsed + epsilon) / Double(interval)).rounded(.down))
    }

    // MARK: - 수중 tick 판정

    nonisolated enum Alert: Equatable {
        case depthMark(meters: Double)
        case timeMark(seconds: Int)
    }

    nonisolated struct Decision: Equatable {
        var marks: DiveMarks
        var alert: Alert?
    }

    /// 잠수 중 1 tick의 정보 알림 판정.
    /// - Parameters:
    ///   - depth: 현재 수심(m). 수심을 쓰지 않는 경로(STA/DYN)는 nil.
    ///   - elapsed: 이번 잠수 경과(초).
    ///   - submerged: 실제로 수중인가 — 수심 경로는 수면 수심 아래, 수동 경로는 타이머 진행 중.
    ///   - targetFiredThisTick: 이 tick에 목표 수심 알림이 울렸다.
    ///   - targetAnnounced: 목표 수심 알림이 이번 잠수에서 **이미** 울렸다(이 tick 포함 · 재개 시 이미 지난 목표 포함).
    ///     목표 근처 표지의 흡수는 이것이 참일 때만이다 — 아직 안 울린 목표가 통과를 알렸다고 가정하지 않는다.
    ///   - warningThisTick: 이 tick에 경고성 이벤트가 났다.
    static func evaluate(depth: Double?, elapsed: TimeInterval, submerged: Bool, config: Config,
                         marks: DiveMarks, targetFiredThisTick: Bool, targetAnnounced: Bool,
                         warningThisTick: Bool) -> Decision {
        var marks = marks
        var alert: Alert? = nil

        // (1) 수심 표지 — 모든 비교가 미터다(표시 단위는 이 함수에 들어오지 않는다).
        if let interval = config.depthIntervalMeters, let depth {
            let k = depthMarkIndex(depth: depth, interval: interval)
            if k > marks.depthMark, !warningThisTick {
                let meters = Double(k) * interval
                let nearTarget = config.targetDepthMeters.map { abs(meters - $0) <= targetMergeWindowMeters } ?? false
                if targetFiredThisTick || (targetAnnounced && nearTarget) {
                    // 목표 알림이 이 통과를 알렸다 — 소진(보류분 포함).
                    marks.depthMark = k
                    marks.heldDepthMark = 0
                } else if nearTarget {
                    // 목표 창 안의 얕은 표지 — 목표가 먼저(또는 단독으로) 알린다. 보류: 울리지도 소진하지도 않는다.
                    marks.heldDepthMark = k
                } else {
                    marks.depthMark = k
                    marks.heldDepthMark = 0
                    alert = .depthMark(meters: meters)
                }
            } else if marks.heldDepthMark > marks.depthMark, !warningThisTick {
                let heldMeters = Double(marks.heldDepthMark) * interval
                if targetFiredThisTick || targetAnnounced {
                    marks.depthMark = marks.heldDepthMark        // 목표가 울렸다 — 보류분은 목표가 알렸다
                    marks.heldDepthMark = 0
                } else if depth <= heldMeters - targetMergeWindowMeters {
                    // 목표에 닿지 않고 돌아섰다(표지 수심에서 창만큼 올라왔다) — 지나간 표지를 이제 알린다.
                    marks.depthMark = marks.heldDepthMark
                    marks.heldDepthMark = 0
                    alert = .depthMark(meters: heldMeters)
                }
            }
        }

        // (2) 시간 표지
        if let interval = config.timeIntervalSec, submerged {
            let k = timeMarkIndex(elapsed: elapsed, interval: interval)
            if k >= 1, k > marks.timeMark {
                let seconds = k * interval
                let reserved = config.reservedSeconds.contains { abs(Double(seconds - $0)) <= reservedTimeMergeWindowSec }
                if reserved {
                    marks.timeMark = k                                   // 다른 시간 알림이 이 순간을 알린다
                } else if alert == nil, !targetFiredThisTick, !warningThisTick {
                    marks.timeMark = k
                    alert = .timeMark(seconds: seconds)
                }
                // 그 밖(다른 알림에 밀림)은 소진하지 않고 다음 tick으로 미룬다.
            }
        }

        return Decision(marks: marks, alert: alert)
    }

    // MARK: - 수면 휴식

    /// 휴식 알림이 실제로 울릴 시각(초). 사용자 타이머와 권장 휴식 중 **늦은 쪽**이다.
    /// - Parameters:
    ///   - restAlertSec: 사용자 타이머(nil = 꺼짐).
    ///   - recommendedRest: 휴식 부족 경고가 비교하는 권장 휴식(초). 경고가 꺼져 있으면 nil — 그때는 타이머 그대로.
    /// - Returns: nil = 꺼짐. 권장 휴식은 올림한다(3:00.4면 3:01) — 배너 값이 권장보다 이르게 찍히지 않게.
    static func effectiveRestAlertSec(restAlertSec: Int?, recommendedRest: Double?) -> Int? {
        guard let target = restAlertSec, target > 0 else { return nil }
        guard let recommended = recommendedRest, recommended.isFinite, recommended > Double(target) else { return target }
        return Int(recommended.rounded(.up))
    }

    /// 휴식 타이머가 설정 시간에 닿았는가 — 휴식마다 한 번. 첫 잠수 전(휴식 타이머 없음)에는 울리지 않는다.
    ///   `restAlertSec`에는 `effectiveRestAlertSec`의 결과를 넘긴다.
    static func restAlertDue(restElapsed: TimeInterval, restAlertSec: Int?, hasRestTimer: Bool, alreadyFired: Bool) -> Bool {
        guard let target = restAlertSec, target > 0, hasRestTimer, !alreadyFired else { return false }
        return restElapsed.isFinite && restElapsed >= Double(target)
    }

    /// 크래시 재개 시 휴식 알림 래치의 초기값 — 재개 시점에 이미 설정 시간을 넘겼으면 크래시 전에 울렸을 수 있으므로
    ///   다시 울리지 않는다(true). 아직 못 미쳤으면 정상대로 한 번 울린다(false). `restAlertSec`는 `effectiveRestAlertSec`의 결과.
    static func restAlreadyPassedAtResume(restAlertSec: Int?, lastSurfaceAt: Date?, now: Date) -> Bool {
        guard let target = restAlertSec, target > 0, let last = lastSurfaceAt else { return false }
        return now.timeIntervalSince(last) >= Double(target)
    }
}
