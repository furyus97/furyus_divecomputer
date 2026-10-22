//
//  FreediveUIPreviewEntry.swift
//  DiveComputer (Watch) — DEBUG ONLY
//
//  v2.0 (P1): 프리다이빙 UI 시각 검증 하네스 — 출시 게이트(FreediveThresholds.freediveEnabled)를
//  건드리지 않고 FreediveMainScreen '화면만' 직접 마운트해 49mm 레이아웃(잘림/축소/긴 언어)을 검증한다.
//  세션 배선(DiveMainView)·워크아웃·워터락·설정 흐름은 전혀 사용하지 않는다(순수 렌더 전용).
//
//  사용: 시뮬레이터에서
//    defaults write <bundle> FreediveUIPreview -bool YES
//    defaults write <bundle> FreediveUIPreviewMode -string dyn_done   (아래 모드 중 하나)
//  모드: startup_pending / startup_blocked / depth_ready / depth_dive / depth_lost / depth_delayed / depth_rest /
//        dyn_ready / dyn_run / dyn_no_sensor / dyn_timer_only / dyn_done / dyn_laps /
//        sta_ready / sta_run / sta_done (상태명 뒤 `_locked`를 붙이면 Water Lock UI)
//

import SwiftUI

#if os(watchOS)
#if DEBUG

struct FreediveUIPreviewEntry: View {
    @StateObject private var engine = FreediveStateEngine()
    @StateObject private var previewDepthStream = LiveDepthStream()
    @State private var seeded = false

    private var mode: String {
        UserDefaults.standard.string(forKey: "FreediveUIPreviewMode") ?? "depth_rest"
    }

    private var stateMode: String {
        mode.hasSuffix("_locked") ? String(mode.dropLast("_locked".count)) : mode
    }

    private var previewsWaterLock: Bool { mode.hasSuffix("_locked") }

    private var discipline: FreediveDiscipline {
        switch stateMode {
        case "dyn_ready", "dyn_run", "dyn_no_sensor", "dyn_timer_only", "dyn_done", "dyn_laps": return .dynamicApnea
        case "sta_ready", "sta_run", "sta_done":                                  return .staticApnea
        default:                                 return .depth
        }
    }

    /// v1.1.7 (2026-09): 시안 페이지 직접 미리보기 — `ref_depth0/1/2`, `ref_dyn0/1/2`, `ref_sta0/1/2`.
    ///   세션 배선 없이 FreediveReferencePager만 마운트해 레이아웃을 캡처 검증한다.
    private var referencePageIndex: Int? {
        guard mode.hasPrefix("ref_") else { return nil }
        // v1.1.7: `_lost` 접미사 → 수심 신호 상실 상태로 렌더(계기 페이지의 스테일 표시 검증용).
        var base = mode
        for suf in ["_lost", "_delayed", "_rest", "_ft"] where base.hasSuffix(suf) { base = String(base.dropLast(suf.count)) }
        return Int(String(base.suffix(1)))
    }
    private var referenceSignalLost: Bool { mode.hasSuffix("_lost") }
    // `_delayed` → 수심 신호 지연(5 s 넘게 새 측정 없음) 상태로 렌더 — 주의색 숫자·기호 캡처 검증용.
    private var referenceSignalDelayed: Bool { mode.hasSuffix("_delayed") }
    /// v2.0: `_rest` → 수면 회복 상태로 시딩(직전 잠수 값 + 권장 대비 휴식 표시 검증).
    ///   세 종목 모두 지원한다 — DYN/STA는 이 상태에서만 LAST … 라벨과
    ///   '경과 0:00 붕괴' 여부가 보인다.
    private var referenceResting: Bool { mode.hasSuffix("_rest") }
    /// v2.0: `_ft` → 피트 설정으로 렌더(레일 눈금 라벨 환산 검증용).
    private var referenceFeet: Bool { mode.hasSuffix("_ft") }
    /// 2.2: 캡처용 정보 알림 배너 — 단위는 페이저와 같은 규칙(설정 또는 `_ft`).
    private var previewCue: FreediveAlertCue? {
        let unit: DepthUnit = (referenceFeet || WatchSettingsManager.shared.settings.depthUnit == .feet) ? .feet : .meters
        switch UserDefaults.standard.string(forKey: "FreediveUIPreviewCue") {
        case "depth":  return .depthMark(meters: 20, unit: unit)
        case "target": return .targetDepth(meters: 30, unit: unit)
        case "time":   return .diveTime(seconds: 90)
        case "rest":   return .rest(seconds: 120)
        default:       return nil
        }
    }
    private var referenceDiscipline: FreediveDiscipline {
        if mode.hasPrefix("ref_dyn") { return .dynamicApnea }
        if mode.hasPrefix("ref_sta") { return .staticApnea }
        return .depth
    }

    @ViewBuilder
    var body: some View {
        if let page = referencePageIndex {
            FreediveReferencePager(
                engine: engine,
                discipline: referenceDiscipline,
                // v2.1 (2026-09-22): 미리보기도 **현재 설정 단위**를 따른다(`_ft`는 설정과 무관하게 피트를 강제). 종전에는
                //   미터·섭씨 고정이라, 피트·화씨로 설정한 상태에서 이 화면만 `28.4 m · 24 °C`로 나와 '프리다이빙은 단위
                //   변환이 안 된다'로 오판하기 쉬웠다 — 실제 경로(DiveMainView)는 설정 단위를 그대로 넘긴다.
                depthUnit: (referenceFeet || WatchSettingsManager.shared.settings.depthUnit == .feet) ? .feet : .meters,
                temperatureUnit: WatchSettingsManager.shared.settings.temperatureUnit,
                heartRate: 68,
                waterTemperature: 24,
                poolLength: 25,
                poolIsYards: false,
                staTargetSeconds: 180,
                dynTargetDisplay: 75,
                isWaterLockActive: referenceSignalLost,       // 잠금 기호도 함께 확인
                isDepthSignalAvailable: !referenceSignalLost,
                isDepthSignalDelayed: referenceSignalDelayed,
                // v1.1.7: 제어 페이지가 편입되면서 페이지 번호가 종목별로 밀린다(수심: 계기 0~2 + 제어 3,
                //   수동: 제어 0 + 계기 1~3). 캡처 인자는 '계기 페이지 번호'를 그대로 쓰도록 변환한다.
                forcedPage: referenceDiscipline.usesDepthSensor ? page : page + 1,
                // v2.0: `_rest` 접미사 → 수면 회복 상태(직전 잠수 값 + 권장 대비 휴식) 검증용.
                //   엔진을 그 상태로 시딩하는 것은 seedReference가 담당한다.
                controls: { Color.black }
            )
            // 2.2 (프리다이빙 알림): `-FreediveUIPreviewCue depth|target|time|rest` → 정보 알림 배너를 계기 위에 띄워
            //   캡처한다(시계 영역·폭·가림 검증). 실제 경로(DiveMainView)와 같은 오버레이 모디파이어를 쓴다.
            .modifier(FreediveAlertCueOverlay(cue: previewCue, accent: FreediveAccent(referenceDiscipline).color))
            .onAppear { seedReference() }
        } else if mode == "startup_pending" || mode == "startup_blocked" {
            FreediveSessionStartupScreen(
                discipline: .depth,
                depthStyle: .cwt,
                statusText: mode == "startup_blocked"
                    ? "toast.healthkit_required_freedive_depth".localized
                    : "sensor.status.permission_pending".localized,
                isBlocked: mode == "startup_blocked",
                onCancel: { }
            )
        } else {
            FreediveMainScreen(
                engine: engine,
                depthUnit: WatchSettingsManager.shared.settings.depthUnit,   // v2.1: 미리보기도 설정 단위를 따른다
                discipline: discipline,
                depthStyle: .cwt,
                onToggleTimer: {
                    // 프리뷰에서도 실제 계약대로 토글(시작/정지 제스처 검증용)
                    if engine.isManualDiveActive { _ = engine.endManualDive(now: Date()) }
                    else { engine.startManualDive(now: Date()) }
                },
                onEndSession: { },   // 프리뷰: no-op (세션 배선 미사용)
                onSetLaps: { laps in _ = engine.setLapsForLastDive(laps, poolLength: 25) },
                targetDepth: 30,
                maxDiveTime: 180,
                staTargetTime: 180,
                dynTargetDistance: 75,
                dynPoolLength: 25,
                capturesDepth: stateMode != "dyn_timer_only",
                isDepthSignalAvailable: stateMode != "dyn_no_sensor" && stateMode != "depth_lost",
                isDepthSignalDelayed: stateMode == "depth_delayed",
                isWaterLockActive: previewsWaterLock,
                depthStream: previewDepthStream
            )
            .onAppear { seedOnce() }
        }
    }

    /// 시안 페이지 캡처용 시딩 — 시안의 표본값(28.4 m / 32.1 m / 1:24 / 2:36 / 82 m / 03:42)을 재현한다.
    private func seedReference() {
        guard !seeded else { return }
        seeded = true
        let now = Date()
        engine.startSession(logTag: referenceDiscipline.logTag(depthStyle: .cwt))
        switch referenceDiscipline {
        case .depth:
            // 앞선 잠수 하나(최대 32.1 m)를 남겨 MAX/AVG와 수면휴식이 채워지게 한다.
            let start = now.addingTimeInterval(-300)
            var prevD = 0.0
            for i in 0...84 {
                let t = Double(i)
                let d = 32.1 * sin(.pi * t / 84.0)
                _ = engine.tick(FreediveStateEngine.Input(depth: d, velocity: d - prevD,
                                                          now: start.addingTimeInterval(t),
                                                          isSensorUnavailable: false))
                engine.recordHeartRate(Int(72 - 20 * sin(.pi * t / 84.0)))
                prevD = d
            }
            for i in 0...30 {
                _ = engine.tick(FreediveStateEngine.Input(depth: 0, velocity: 0,
                                                          now: start.addingTimeInterval(85 + Double(i)),
                                                          isSensorUnavailable: false))
            }
            // v2.0: 회복 모드에서는 진행 중 잠수를 시딩하지 않는다 — 수면에서 멈춘 상태 그대로 둔다.
            if referenceResting { return }
            // 진행 중 잠수 — 84초 경과, 현재 28.4 m
            let dive = now.addingTimeInterval(-84)
            prevD = 0
            for i in 0...84 {
                let t = Double(i)
                // 실제 잠수 모양으로 시딩한다: 32.1 m까지 하강 → 상승 중, 현재 28.4 m(시안 표본값).
                //   단조 램프는 프로파일 그래프를 대각선 한 줄로 만들고, 완전한 사인은 현재 수심을
                //   0으로 끝내 캡처가 시안과 달라진다.
                let d = t <= 50 ? 32.1 * (t / 50.0) : 32.1 - (32.1 - 28.4) * ((t - 50.0) / 34.0)
                _ = engine.tick(FreediveStateEngine.Input(depth: d, velocity: d - prevD,
                                                          now: dive.addingTimeInterval(t),
                                                          isSensorUnavailable: false))
                engine.recordHeartRate(Int(68 - 16 * min(1, t / 60)))
                prevD = d
            }
        case .dynamicApnea, .dynamicNoFins:
            // 완료된 랩 잠수 세 번(각 25 m 풀) — 거리 82 m·페이스 1:02 근처를 재현.
            for i in 0..<3 {
                let s0 = now.addingTimeInterval(-600 + Double(i) * 150)
                engine.startManualDive(now: s0)
                _ = engine.endManualDive(now: s0.addingTimeInterval(62))
                _ = engine.setLapsForLastDive(1, poolLength: 27.3)
            }
            engine.recordHeartRate(68)
            // v2.0: 회복 모드는 직전 랩을 끝낸 그대로 둔다 — 라벨이 LAST REP/LAST LAPS/LAST TIME으로
            //   바뀌는지, 시간이 0:00으로 붕괴하지 않는지가 이 상태에서만 보인다.
            if referenceResting { return }
            engine.startManualDive(now: now.addingTimeInterval(-84))
            // 경과 시간은 틱에서 갱신된다 — 캡처가 0:00으로 굳지 않게 한 번 돌린다.
            engine.tickManual(now: now, depth: 0, captureDepth: false)
        case .staticApnea:
            let holdStart = now.addingTimeInterval(-222)                // 03:42
            engine.startManualDive(now: holdStart)
            for i in 0..<40 {
                engine.recordHeartRate(Int(72 - 24 * min(1.0, Double(i) / 25.0)))
            }
            engine.recordHeartRate(52)
            // v2.0: 회복 모드는 홀드를 끝낸 직후 상태 — 링과 큰 숫자가 직전 홀드를 유지하는지 본다.
            if referenceResting {
                _ = engine.endManualDive(now: now)
                return
            }
            engine.tickManual(now: now, depth: 0, captureDepth: false)
        }
    }

    /// 모드별 엔진 시딩 — 전부 공개 API(엔진 계약)만 사용, 시각 주입으로 결정적 상태 구성.
    private func seedOnce() {
        guard !seeded else { return }
        seeded = true
        let now = Date()
        engine.startSession(logTag: discipline.logTag(depthStyle: .cwt))

        func depthDive(to depth: Double, start: Date) {
            // 하강 → 유지: sustain(1s)을 넘겨 .diving 진입 후 목표 수심 유지
            _ = engine.tick(.init(depth: 2.0, velocity: 1.0, now: start, isSensorUnavailable: false))
            _ = engine.tick(.init(depth: depth, velocity: 0.5, now: start.addingTimeInterval(2), isSensorUnavailable: false))
            _ = engine.tick(.init(depth: depth, velocity: 0, now: now, isSensorUnavailable: false))
        }
        func finishDepthDive(max: Double, dur: TimeInterval, endedAgo: TimeInterval) {
            let start = now.addingTimeInterval(-endedAgo - dur)
            _ = engine.tick(.init(depth: 2.0, velocity: 1.0, now: start, isSensorUnavailable: false))
            _ = engine.tick(.init(depth: max, velocity: 0.5, now: start.addingTimeInterval(2), isSensorUnavailable: false))
            // .diving 진입 '후' 심도 tick — currentDiveMaxDepth에 실제 최대수심 기록(유효성 필터 통과용)
            _ = engine.tick(.init(depth: max, velocity: 0, now: start.addingTimeInterval(10), isSensorUnavailable: false))
            let surf = start.addingTimeInterval(dur)
            _ = engine.tick(.init(depth: 0.2, velocity: -1.0, now: surf, isSensorUnavailable: false))
            _ = engine.tick(.init(depth: 0.2, velocity: 0, now: surf.addingTimeInterval(2), isSensorUnavailable: false))
            _ = engine.tick(.init(depth: 0.1, velocity: 0, now: now, isSensorUnavailable: false))
        }

        defer {
            // v2.0 (P0 오염 방지): 시딩이 남긴 영속 세션/orphan을 즉시 소거 — 프리뷰 잔재가
            //   다음 정상 실행에서 '재개 가능 세션'이나 가짜 복구 로그로 둔갑하지 않게(렌더 상태는 메모리 유지).
            FreediveStateEngine.clearOrphanState()
        }
        switch stateMode {
        case "depth_dive", "depth_delayed":
            depthDive(to: 12.4, start: now.addingTimeInterval(-45))
        case "depth_lost":
            depthDive(to: 12.4, start: now.addingTimeInterval(-45))
            _ = engine.tick(.init(depth: 12.4, velocity: 0, now: now, isSensorUnavailable: true))
        case "depth_rest":
            finishDepthDive(max: 18.2, dur: 62, endedAgo: 95)
        case "dyn_run":
            engine.startManualDive(now: now.addingTimeInterval(-48))
            _ = engine.tickManual(now: now, depth: 1.1, captureDepth: true)
        case "dyn_no_sensor":
            engine.startManualDive(now: now.addingTimeInterval(-48))
            _ = engine.tickManual(now: now, depth: 1.1, captureDepth: true, isSensorUnavailable: true)
        case "dyn_timer_only":
            engine.startManualDive(now: now.addingTimeInterval(-48))
            _ = engine.tickManual(now: now, captureDepth: false, isSensorUnavailable: false)
        case "dyn_done":       // P1 위험 화면: 랩 미입력 + 휴식 + 안내 + 종료 버튼 동시 노출(최대 스택)
            engine.startManualDive(now: now.addingTimeInterval(-55))
            _ = engine.endManualDive(now: now.addingTimeInterval(-20))
            _ = engine.tickManual(now: now)
        case "dyn_laps":       // 랩 입력 후 상태(거리 표기)
            engine.startManualDive(now: now.addingTimeInterval(-55))
            _ = engine.endManualDive(now: now.addingTimeInterval(-20))
            _ = engine.setLapsForLastDive(3, poolLength: 25)
            _ = engine.tickManual(now: now)
        case "sta_run":
            engine.startManualDive(now: now.addingTimeInterval(-73))
            _ = engine.tickManual(now: now)
        case "sta_done":
            engine.startManualDive(now: now.addingTimeInterval(-200))
            _ = engine.endManualDive(now: now.addingTimeInterval(-30))
            _ = engine.tickManual(now: now)
        default:
            break
        }
    }
}

#endif
#endif
