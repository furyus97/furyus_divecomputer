//
//  OxygenExposureRestore.swift
//  watch Watch App
//
//  v2.2 (cns 레인, 오너 결정 2026-09-27 §3): 산소 노출 장부가 **없을 때**(2.1.x에서 올라온 첫 실행, 손상, 원격 초기화 뒤)
//  최근 워치 로그로 잔류 CNS와 24시간 OTU를 **다시 계산**한다. 무조건 0으로 시작하지 않는다.
//
//  규칙:
//   · 대상은 최근 24시간 안에 **끝난** 스쿠버 로그다(프리다이브 세션 제외 — 라이브 장부도 프리다이브를 적산하지 않는다).
//     24시간 이전에 끝난 다이브는 지금 시점에 모델상 16 반감기 이상 배출돼 CNS의 0.002 % 미만만 남는다 — 모델 자신의
//     24시간 초기화 규칙(OxygenToxicity.cnsResetAfterSeconds)과 같은 경계다. 그래서 그 다이브들의 데이터가 완전한지는 묻지 않는다.
//   · 한 다이브를 다시 계산하려면 **수심 프로파일과 가스가 둘 다** 있어야 한다: 탱크 O₂ %가 기록돼 있고(없으면 공기로 가정하지
//     않는다), 프로파일이 다이브를 덮어야 한다(시작 2분 안에 첫 샘플, 기간의 90 % 이상, 샘플 간격 5분 이하). 크래시 복구로
//     저장된 로그(새 프로세스의 빈 버퍼·재개 이후 샘플만)는 여기서 걸러진다.
//   · 다시 계산할 수 없는 다이브가 하나라도 창 안에 있으면 그 뒤의 잔류는 **'알 수 없음(데이터 부족)'**이다 — 0으로 가정한
//     허위 정확도를 만들지 않는다(OxygenExposureLedger.recordingUnknownDive). 그 상태는 **데이터가 부족했던 다이브** 종료 24시간 뒤
//     풀린다 — 뒤 다이브들이 연장하지 않는다(OxygenExposureLedger.cnsUnknownUntil, 리뷰 2026-09-27).
//   · 다이브 사이 수면 배출은 라이브 장부와 같은 **반감기 90분 모델**이다. 이것은 **모델링 가정**이다 — NOAA 표는 수면 배출을
//     정하지 않는다. Baker(1998)와 NOAA 표를 쓰는 다이브 컴퓨터의 통상 관례를 따른 값이다(OxygenToxicity.cnsHalfLifeMinutes).
//   · ppO₂는 라이브 알람과 **같은 원천**이다 — DecoEngine.computePPO2(주위압 1 + 수심/10) × DiveCoreEngine.alarmFO2(O₂ 21~40 %
//     클램프). 구간은 이웃한 두 샘플 중 큰 ppO₂로 센다(OxygenToxicity.exposure — 보수 방향). 라이브 적산(1 Hz, 알람 수심)과는
//     2초 샘플 간격만큼 다를 수 있다 — 재구성값이다.
//   · 가져온 다이브(아이폰 전용, 오너 결정 §7)는 워치 로그가 아니므로 여기에 들어오지 않는다.
//
//  순수 함수만 둔다(OxygenExposureRestoreTests가 표로 고정). SwiftData·저장소 배선은 DiveLogStore.restoreOxygenLedgerIfNeeded.
//

import Foundation

/// 복원 입력 — 워치 로그 한 건(SwiftData 레코드 또는 저장 대기 항목)에서 필요한 것만.
nonisolated struct OxygenRestoreDive: Equatable {
    struct Sample: Equatable {
        var seconds: Double       // 다이브 시작 후 경과(초)
        var depthMeters: Double
    }

    var start: Date
    var end: Date
    /// 다이브 시간(초) — 프로파일 덮음 판정의 기준(DiveLogRecord.duration).
    var durationSeconds: Double
    var isScuba: Bool
    var profile: [Sample]
    /// 탱크 O₂ % — nil이면 기록이 없다. **공기로 가정하지 않는다.**
    var oxygenPercent: Int?
}

nonisolated enum OxygenExposureRestore {

    /// 한 다이브를 다시 계산할 수 있는가.
    enum Verdict: Equatable {
        case recomputable
        case missingGas
        case insufficientProfile
    }

    /// 첫 샘플이 다이브 시작에서 이만큼 안에 있어야 한다(초).
    static let maxStartOffsetSeconds: Double = 120
    /// 프로파일이 다이브 시간의 이만큼 이상을 덮어야 한다.
    static let minCoverageFraction: Double = 0.9
    /// 이웃한 두 샘플 사이의 최대 간격(초) — 넘으면 그 사이를 알 수 없다.
    static let maxSampleGapSeconds: Double = 300

    static func verdict(_ dive: OxygenRestoreDive) -> Verdict {
        guard dive.oxygenPercent != nil else { return .missingGas }
        let samples = cleanProfile(dive.profile)
        guard samples.count >= 2,
              dive.durationSeconds.isFinite, dive.durationSeconds > 0,
              let first = samples.first, let last = samples.last,
              first.seconds <= maxStartOffsetSeconds,
              last.seconds >= dive.durationSeconds * minCoverageFraction else { return .insufficientProfile }
        for i in 1..<samples.count where samples[i].seconds - samples[i - 1].seconds > maxSampleGapSeconds {
            return .insufficientProfile
        }
        return .recomputable
    }

    /// 다시 계산한 이 다이브만의 노출(잔류 제외). 계산할 수 없으면 nil — 값을 지어내지 않는다.
    static func exposure(_ dive: OxygenRestoreDive) -> OxygenToxicity.Exposure? {
        guard verdict(dive) == .recomputable, let o2 = dive.oxygenPercent else { return nil }
        let fO2 = DiveCoreEngine.alarmFO2(tankO2Percent: o2)
        let points = cleanProfile(dive.profile).map {
            OxygenToxicity.ProfilePoint(seconds: $0.seconds,
                                        ppO2: DecoEngine.computePPO2(depth: max(0, $0.depthMeters), fO2: fO2))
        }
        return OxygenToxicity.exposure(profile: points)
    }

    /// 최근 로그로 다시 짠 장부. 창(최근 24시간 안에 끝남) 안의 스쿠버 다이브를 시작 순으로 잇는다.
    static func ledger(from dives: [OxygenRestoreDive], now: Date) -> OxygenExposureLedger {
        let window = dives
            .filter { $0.isScuba && now.timeIntervalSince($0.end) < OxygenToxicity.cnsResetAfterSeconds }
            .sorted { $0.start < $1.start }
        var ledger = OxygenExposureLedger()
        for dive in window {
            if let e = exposure(dive) {
                let start = ledger.startingDive(at: dive.start)
                let state = OxygenExposureState(startCNSPercent: start.startCNSPercent,
                                                cnsPercent: start.startCNSPercent + e.cnsPercent,
                                                otu: e.otu,
                                                residualKnown: start.residualKnown,
                                                exceededModelRange: e.exceededModelRange)
                ledger = ledger.recordingDiveEnd(at: dive.end, state: state)
            } else {
                ledger = ledger.recordingUnknownDive(start: dive.start, end: dive.end)
            }
        }
        return ledger
    }

    /// 유한한 샘플만, 시간순, 같은 시각은 하나로.
    static func cleanProfile(_ profile: [OxygenRestoreDive.Sample]) -> [OxygenRestoreDive.Sample] {
        let finite = profile.filter { $0.seconds.isFinite && $0.depthMeters.isFinite && $0.seconds >= 0 }
            .sorted { $0.seconds < $1.seconds }
        var out: [OxygenRestoreDive.Sample] = []
        for s in finite where out.last?.seconds != s.seconds { out.append(s) }
        return out
    }
}
