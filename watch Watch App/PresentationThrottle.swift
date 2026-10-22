//
//  PresentationThrottle.swift
//  DiveComputer
//
//  UI 표시 값 스로틀링 — Layer 3 (PresentationLayer)
//
//  역할:
//    - 모든 UI 표시 값을 한 곳에서 관리
//    - 수심 데드밴드: |변화| < 0.1m → UI 업데이트 억제
//    - Phase min-hold: 최소 1.5초 유지 → 경계 깜빡임 방지
//    - NDL 스냅: 5분 단위 + 최소 3초 유지
//    - Ceiling 데드밴드: |변화| < 0.3m → 억제
//    - Ascent Rate EMA: α=0.3 추가 스무딩 + 0.5 m/min 데드밴드
//    - Depth 포맷: 정수 표시 정책 (상용급 안정성)
//    - 1Hz 주기에서만 값 갱신 (Timer 기반)
//    - DiveMainView가 이 객체만 @ObservedObject로 관찰
//
//  이점:
//    - @Published 프로퍼티 변경 시에만 SwiftUI body 재평가
//    - 데드밴드로 인해 불필요한 body 호출 제거 → UI 깜빡임 해결
//    - Phase min-hold로 상태 배지 깜빡임 원천 차단
//

import Foundation
import SwiftUI
import Combine

#if os(watchOS)

/// UI 표시 전용 프로퍼티 — DiveMainView가 이 객체를 관찰
@MainActor
final class PresentationThrottle: ObservableObject {

    // MARK: - Depth

    /// 표시 수심 (m) — dead zone 적용
    @Published private(set) var depth: Double = 0.0

    /// 표시 수심 포맷 문자열 — 안정적 정수 표시 정책 적용
    @Published private(set) var depthFormatted: String = "0"

    /// 최대 수심 (m)
    @Published private(set) var maxDepth: Double = 0.0

    /// 최대 수심 포맷 문자열
    @Published private(set) var maxDepthFormatted: String = "0"

    /// 평균 수심 (m)
    @Published private(set) var avgDepth: Double = 0.0

    /// 평균 수심 포맷 문자열
    @Published private(set) var avgDepthFormatted: String = "0"

    // MARK: - Ascent Rate

    /// 상승 속도 (m/min, 음수=상승) — UI 표시용, EMA 스무딩 적용
    @Published private(set) var ascentRateDisplay: Double = 0.0
    /// 속도를 모른다(띄엄띄엄 구간에서 새 측정이 한동안 도착하지 않았다) — ASC RATE는 0이 아니라 '--'로 그린다.
    @Published private(set) var ascentRateUnknown: Bool = false

    // MARK: - Deco / NDL

    /// NDL (분) — 5분 단위 스냅 + 최소 3초 유지
    @Published private(set) var ndl: Int = 99

    /// 감압 천장 (m) — 0.3m 데드밴드 적용
    @Published private(set) var ceiling: Double = 0.0

    /// 감압 필요 여부
    @Published private(set) var decoRequired: Bool = false

    // MARK: - Time

    /// 다이빙 시간 (초)
    @Published private(set) var diveSeconds: Int = 0

    /// 다이빙 시간 포맷 문자열
    @Published private(set) var diveTimeFormatted: String = "0:00"

    // MARK: - Vitals

    /// 수온 (°C)
    @Published private(set) var temperature: Int = 0

    /// 심박수 (BPM)
    @Published private(set) var heartRate: Int = 0

    // MARK: - Safety Stop

    /// 안전정지 잔여 시간 (초) — 1초 단위 유지, 변화 데드밴드 적용
    @Published private(set) var safetyStopSeconds: Int = 0

    /// 안전정지 필요 여부
    @Published private(set) var safetyStopRequired: Bool = false

    /// 안전정지 완료 여부
    @Published private(set) var safetyStopCompleted: Bool = false

    /// 안전정지 오버레이 표시
    @Published private(set) var showSafetyStopOverlay: Bool = false

    // MARK: - State (Presentation Phase — 내부 phase와 분리)

    /// UI 표시용 Phase — 최소 유지 시간(1.5초) 보장
    @Published private(set) var phase: DivePhaseV2 = .idle

    /// PPO2
    @Published private(set) var ppo2: Double = 0.0

    /// 센서 신선도
    @Published private(set) var sensorFreshness: SensorFreshness = .live

    /// 배터리 레벨 (0.0~1.0)
    @Published private(set) var batteryLevel: Float = 1.0

    // MARK: - Waterlock Release

    /// 워터락 해제 안전 여부 (UI 표시용)
    @Published private(set) var isWaterlockReleaseSafe: Bool = false

    /// 실제 워터락 ON 상태일 때만 true
    @Published private(set) var isWaterlockActive: Bool = false

    // MARK: - Alarm

    /// 알람 배너 상태
    @Published private(set) var alarmBanner: AlarmBannerState = .idle

    /// 활성 알람 목록
    @Published private(set) var activeAlarms: [ActiveAlarm] = []

    // MARK: - Deadband / Min-Hold State (Internal)

    /// 수심 데드밴드: 마지막 발행 수심
    private var lastPublishedDepth: Double = 0.0

    /// Phase min-hold: 마지막 phase 변경 시각
    private var lastPhaseChangeTime: Date = .distantPast

    /// Phase min-hold: 현재 표시 중인 phase
    private var currentPresentationPhase: DivePhaseV2 = .idle

    /// Phase min-hold: 보류 중인 phase (min-hold 미충족 시)
    private var pendingPhase: DivePhaseV2? = nil

    /// NDL min-hold: 마지막 NDL 변경 시각
    private var lastNDLChangeTime: Date = .distantPast

    /// NDL min-hold: 마지막 발행 NDL
    private var lastPublishedNDL: Int = 99

    /// Ceiling 데드밴드: 마지막 발행 값
    private var lastPublishedCeiling: Double = 0.0

    /// Ascent Rate EMA: 스무딩된 값 (m/min)
    private var smoothedAscentRate: Double = 0.0

    /// Ascent Rate 데드밴드: 마지막 발행 값
    private var lastPublishedAscentRate: Double = 0.0

    /// Safety Stop 데드밴드: 마지막 발행 값
    private var lastPublishedSafetyStopSeconds: Int = 0

    /// Heart Rate 데드밴드: 마지막 발행 값
    private var lastPublishedHeartRate: Int = 0

    // MARK: - Public API

    /// DiveCoordinator에서 매 틱마다 호출하여 UI 값 갱신
    func update(
        displayDepth: Double,
        maxDepth: Double,
        avgDepth: Double,
        ascentRate: Double,
        ndl: Int,
        ceiling: Double,
        decoRequired: Bool,
        diveSeconds: Int,
        temperature: Int,
        heartRate: Int,
        safetyStopSeconds: Int,
        safetyStopRequired: Bool,
        safetyStopCompleted: Bool,
        showSafetyStopOverlay: Bool,
        phase: DivePhaseV2,
        ppo2: Double,
        sensorFreshness: SensorFreshness,
        alarmBanner: AlarmBannerState,
        activeAlarms: [ActiveAlarm],
        isWaterlockReleaseSafe: Bool = false,
        isWaterlockActive: Bool = false,
        ascentRateIsMeasuredPair: Bool = false,
        ascentRateUnknown: Bool = false
    ) {
        let now = Date()

        // ── 1. Depth Deadband ──
        // v1.1.2 (2026-06 audit CADENCE-01): 깊이 발행을 publishDepthIfChanged로 일원화.
        //   동일 로직을 100ms liveDepth 스트림(updateDepthFast)에서도 호출 → 큰 수심 숫자가 1Hz tick이
        //   아니라 sub-second로 갱신(애플 Depth 앱 수준). 둘 다 같은 소스(vm.depth)+lastPublishedDepth 공유라 충돌 없음.
        publishDepthIfChanged(displayDepth)

        // ── 2. Max/Avg Depth ──
        self.maxDepth = maxDepth
        self.maxDepthFormatted = formatDepthStable(maxDepth)
        self.avgDepth = avgDepth
        self.avgDepthFormatted = formatDepthStable(avgDepth)

        // ── 3. Ascent Rate: EMA 스무딩 + 데드밴드 ──
        // α=0.3 EMA로 계단형 변화 스무딩
        let alpha = DiveThresholds.ascentRateDisplayEMA
        self.ascentRateUnknown = ascentRateUnknown
        if ascentRateUnknown {
            // 속도를 모른다(표시는 '--') — 지난 값의 꼬리를 남기지 않는다. 다음 측정 쌍이 오면 그 속도에서 시작한다.
            smoothedAscentRate = 0.0
        } else if ascentRateIsMeasuredPair {
            // 측정 쌍의 속도는 이미 측정 간격에 걸친 평균이다 — EMA를 얹으면 18 m/min 쌍이 5·9·12·14로 올라가며 실제보다 낮게 읽힌다.
            smoothedAscentRate = ascentRate
        } else {
            smoothedAscentRate = alpha * ascentRate + (1.0 - alpha) * smoothedAscentRate
        }
        // 0.5 m/min 미만 변화는 UI 반영 안 함
        if abs(smoothedAscentRate - lastPublishedAscentRate) >= DiveThresholds.ascentRateDeadbandChange
           || smoothedAscentRate == 0.0 {
            self.ascentRateDisplay = smoothedAscentRate
            lastPublishedAscentRate = smoothedAscentRate
        }

        // ── 4. NDL: 스냅 + min-hold ──
        updateNDL(rawNDL: ndl, now: now)

        // ── 5. Ceiling: 데드밴드 ──
        if abs(ceiling - lastPublishedCeiling) >= DiveThresholds.ceilingDeadbandChange
           || ceiling == 0.0 {
            self.ceiling = ceiling
            lastPublishedCeiling = ceiling
        }

        // ── 6. Phase: min-hold ──
        updatePhase(newPhase: phase, now: now)

        // ── 7. Safety Stop: 데드밴드 ──
        if abs(safetyStopSeconds - lastPublishedSafetyStopSeconds) >= DiveThresholds.safetyStopDisplayDeadband {
            self.safetyStopSeconds = safetyStopSeconds
            lastPublishedSafetyStopSeconds = safetyStopSeconds
        }

        // ── 8. Waterlock Release: idle 상태에서 숨김 ──
        let effectiveWaterlockSafe = isWaterlockActive && isWaterlockReleaseSafe && (phase != .idle)
        self.isWaterlockReleaseSafe = effectiveWaterlockSafe
        self.isWaterlockActive = isWaterlockActive

        // ── 9. Heart Rate: ±2 BPM 데드밴드 ──
        if abs(heartRate - lastPublishedHeartRate) >= 2 || heartRate == 0 {
            self.heartRate = heartRate
            lastPublishedHeartRate = heartRate
        }

        // ── Direct assignments (1Hz throttle이므로 추가 데드밴드 불필요) ──
        self.decoRequired = decoRequired
        self.diveSeconds = diveSeconds
        self.diveTimeFormatted = formatDiveTime(diveSeconds)
        self.temperature = temperature
        self.safetyStopRequired = safetyStopRequired
        self.safetyStopCompleted = safetyStopCompleted
        self.showSafetyStopOverlay = showSafetyStopOverlay
        self.ppo2 = ppo2
        self.sensorFreshness = sensorFreshness
        self.alarmBanner = alarmBanner
        self.activeAlarms = activeAlarms
    }

    /// 리셋 (다이빙 종료 시)
    func reset() {
        depth = 0.0
        depthFormatted = "0"
        maxDepth = 0.0
        maxDepthFormatted = "0"
        avgDepth = 0.0
        avgDepthFormatted = "0"
        ascentRateDisplay = 0.0
        ascentRateUnknown = false
        ndl = 99
        ceiling = 0.0
        decoRequired = false
        diveSeconds = 0
        diveTimeFormatted = "0:00"
        temperature = 0
        safetyStopSeconds = 0
        safetyStopRequired = false
        safetyStopCompleted = false
        showSafetyStopOverlay = false
        phase = .idle
        ppo2 = 0.0
        alarmBanner = .idle
        activeAlarms = []
        isWaterlockReleaseSafe = false
        isWaterlockActive = false

        // Internal state reset
        lastPublishedDepth = 0.0
        lastPhaseChangeTime = .distantPast
        currentPresentationPhase = .idle
        pendingPhase = nil
        lastNDLChangeTime = .distantPast
        lastPublishedNDL = 99
        lastPublishedCeiling = 0.0
        smoothedAscentRate = 0.0
        lastPublishedAscentRate = 0.0
        lastPublishedSafetyStopSeconds = 0
        lastPublishedHeartRate = 0
    }

    // MARK: - Phase Min-Hold

    /// Phase min-hold 로직
    /// 경계 구간에서 phase가 빠르게 토글되는 것을 방지
    /// 최소 1.5초 유지 후에만 새 phase로 전환
    private func updatePhase(newPhase: DivePhaseV2, now: Date) {
        let holdDuration = now.timeIntervalSince(lastPhaseChangeTime)

        if newPhase != currentPresentationPhase {
            // 새 phase가 요청됨
            if holdDuration >= DiveThresholds.phaseMinHoldSec {
                // 최소 유지 시간 충족 → 즉시 전환
                currentPresentationPhase = newPhase
                self.phase = newPhase
                lastPhaseChangeTime = now
                pendingPhase = nil
            } else {
                // 최소 유지 시간 미충족 → 보류
                pendingPhase = newPhase
            }
        } else {
            // 동일 phase → 보류 해제
            pendingPhase = nil
        }

        // 보류 중인 phase가 있고 유지 시간 충족 시 적용
        if let pending = pendingPhase,
           holdDuration >= DiveThresholds.phaseMinHoldSec {
            currentPresentationPhase = pending
            self.phase = pending
            lastPhaseChangeTime = now
            pendingPhase = nil
        }
    }

    // MARK: - NDL Snap + Min-Hold

    /// NDL 안정화: 5분 단위 스냅 + 최소 3초 유지
    private func updateNDL(rawNDL: Int, now: Date) {
        // NDL >= 99: 무한대 → 항상 99 표시
        let snappedNDL: Int
        if rawNDL >= 99 {
            snappedNDL = 99
        } else {
            // 5분 단위 스냅 (반내림): 17 → 15, 23 → 20
            let snap = DiveThresholds.ndlSnapInterval
            snappedNDL = (rawNDL / snap) * snap
        }

        if snappedNDL != lastPublishedNDL {
            let holdDuration = now.timeIntervalSince(lastNDLChangeTime)
            if holdDuration >= DiveThresholds.ndlMinHoldSec {
                self.ndl = snappedNDL
                lastPublishedNDL = snappedNDL
                lastNDLChangeTime = now
            }
            // min-hold 미충족 → 현재 값 유지
        }
    }

    // MARK: - Depth Format (상용급 안정성)

    /// 수심 포맷 정책:
    /// v3.0: 애플 기본 수심앱 수준 0.1m 정밀도
    /// - depth < 0.05m → "0"
    /// - 0.05m ~ 999m → "X.X" (소수점 1자리)
    /// v1.1.2 (2026-06 audit CADENCE-01): 표시 수심 숫자 전용 고속 갱신 경로.
    ///   DiveViewModel의 100ms liveDepth 스트림에서 호출 → depthFormatted가 1Hz tick1s에 묶이지 않고
    ///   sub-second로 흐름(애플 Depth 앱 반응성). ndl/ceiling/phase/ascentRate 등은 기존 1Hz update()가 계속 담당.
    ///   update()와 동일한 publishDepthIfChanged(같은 lastPublishedDepth) 공유 → 값 충돌·중복 발행 없음. 레이아웃 불변.
    func updateDepthFast(displayDepth: Double) {
        publishDepthIfChanged(displayDepth)
    }

    /// 표시 수심 데드밴드 발행 — update()(1Hz)와 updateDepthFast(100ms)가 공유.
    /// |변화| < uiDeadbandChange → UI 갱신 억제(깜빡임 방지). 0.0m는 항상 통과(수면 스냅 즉시 반영).
    private func publishDepthIfChanged(_ newDepth: Double) {
        if abs(newDepth - lastPublishedDepth) >= DiveThresholds.uiDeadbandChange
           || newDepth == 0.0 {
            self.depth = newDepth
            self.depthFormatted = formatDepthStable(newDepth)
            lastPublishedDepth = newDepth
        }
    }

    private func formatDepthStable(_ depth: Double) -> String {
        if depth < DiveThresholds.uiZeroSnapDepth {
            return "0"
        }
        // 사용자 단위로 변환 — 피트 선택 시 m 숫자가 ft 심볼과 함께 오표시되던 안전 버그 수정.
        // 내부 로직은 m raw(depth/maxDepth 프로퍼티)를 그대로 사용하고, 표시 문자열만 변환.
        // v1.1.7 (2차 감사): 로케일 소수 구분자 통일 — 같은 화면의 MAX/AVG(v5DepthStr → UnitConversion.decimal)는
        //   Locale.current 구분자(예: 독일어 '18,5')를 쓰는데 히어로 수심만 String(format:)의 '.'을 써서
        //   한 화면에 '18,5'와 '18.5'가 동시에 나왔다. 캐시된 NumberFormatter라 10Hz 경로에서도 부담 없음.
        if WatchSettingsManager.shared.settings.depthUnit == .feet {
            return UnitConversion.decimal(UnitConversion.depthInFeet(fromMeters: depth), fractionDigits: 0)  // ft는 정수
        }
        return UnitConversion.decimal(depth, fractionDigits: 1)
    }

    // MARK: - Internal

    private func formatDiveTime(_ seconds: Int) -> String {
        let mins = seconds / 60
        let secs = seconds % 60
        return "\(mins):\(String(format: "%02d", secs))"
    }
}

#endif
