//
//  DiveAggregateStats.swift
//  DiveComputer
//
//  v2.1 (리뉴얼 parity, 오너 결정 2026-09-21): Today 통계 카드의 보조 지표 — 평균 수온·평균 SAC.
//
//  제안서는 홈 통계 카드의 보조 행을 "로그북과 중복"이라며 뺐지만, 로그북 요약에는 평균 수심만 있다.
//  평균 수온과 평균 SAC는 리뉴얼 어디에도 없었고(프로필의 3대 보조 스탯도 같이 빠졌다), 오너가 복원을 결정했다.
//
//  평균 SAC의 출처는 **로그**다. 레거시 홈·프로필은 AI 리포트의 구간별 추정 SAC(`sacProfiles`)를 구간 수로
//  가중해 평균했는데, 그 값은 ① 구간이 많은 다이브에 끌려가고 ② 합성 리포트를 거르지 않으며 ③ 사용자가
//  로그 상세에서 보는 '평균 SAC (추정)'과 맞지 않는다(시드 8건: 리포트 기반 15.7 vs 로그 평균 16.9).
//  여기서는 다이브마다 같은 가중치로, 로그 상세에 찍히는 바로 그 값을 평균한다. '모름'(0)은 값이 아니다 —
//  경계는 로그 상세와 같은 `DiveLogGasDisplay.unknownSACCeiling`.
//
//  v2.1 (2026-09-22, 전체 점검): 스쿠버 최대 수심도 여기서 계산한다(`scubaMaxDepthM`) — 스쿠버 로그가 없으면 nil.
//
//  v2.2 (io, 오너 결정 2026-09-27 §7): **가져온 다이브도 일반 로그북 통계에 들어간다** — 총 다이브·총 시간·최대/평균
//  수심·평균 수온. 통계는 이 앱의 로그와 가져온 다이브를 같은 모양(`LogbookStatSample`)으로 받고, 두 목록을 합치는 곳은
//  뷰모델의 `logbookStatSamples` 한 곳뿐이다(iPhoneDiveViewModel+ImportedLogs.swift).
//  `LogbookStatSample`에는 **시각·프로파일·기체·위치가 없다**. 비행금지·조직 부하·NDL·감압·CNS 이월은 전부 시각과
//  프로파일 없이 계산할 수 없으므로, 통계 입력이 그 경로에 새어 들어갈 길이 구조적으로 없다(LogbookStatisticsIsolationTests).
//  가져온 다이브는 SAC가 없다(원본에 기록된 SAC가 없고, 압력·부피로 새로 계산하지도 않는다) — 평균 SAC에는 들어가지 않는다.
//

import Foundation

/// 로그북 통계의 입력 한 건 — 이 앱의 로그(`DiveLog.logbookStatSample`)와 가져온 다이브(`ImportedDiveLog.logbookStatSample`)가
/// 같은 모양으로 들어온다. 시각·프로파일·기체·위치는 **의도적으로 없다**(파일 머리말).
nonisolated struct LogbookStatSample: Equatable {
    /// 초.
    var duration: TimeInterval
    /// m(저장 단위).
    var maxDepth: Double
    /// m — nil = 모름(가져온 다이브의 원본에 없고 샘플로도 못 구했다). 이 앱의 로그는 저장값 그대로(구 로그의 0 포함 — 종전 규칙).
    var avgDepth: Double?
    /// °C — nil = 기록 없음.
    var waterTempAvg: Double?
    /// L/min 원값 — nil = 없음. 0 이하·`DiveLogGasDisplay.unknownSACCeiling` 이하는 '모름'이라 평균이 거른다.
    var sac: Double?
    /// 스쿠버 통계(최대·평균 수심, SAC)에 들어가는가 — 이 앱의 로그는 프리다이빙이 아닌 것, 가져온 다이브는 스쿠버 증거가 있는 것.
    var countsAsScuba: Bool
}

extension DiveLog {
    /// 종전 [DiveLog] 통계와 같은 규칙으로 옮긴다 — 수온은 모드 무관, 스쿠버 = 프리다이빙이 아닌 로그(모드 없는 옛 로그 포함).
    nonisolated var logbookStatSample: LogbookStatSample {
        LogbookStatSample(duration: duration,
                          maxDepth: maxDepth,
                          avgDepth: avgDepth,
                          waterTempAvg: waterTempAvg,
                          sac: avgSAC,
                          countsAsScuba: (diveMode ?? .scuba) != .freedive)
    }
}

enum DiveAggregateStats {
    /// 평균 수온(°C, 저장 단위) — 수온이 기록된 로그만, 모드 무관. 하나도 없으면 nil(행을 그리지 않는다).
    nonisolated static func averageWaterTempC(_ logs: [DiveLog]) -> Double? {
        averageWaterTempC(samples: logs.map(\.logbookStatSample))
    }

    /// 평균 SAC(L/min) — 스쿠버 로그 중 SAC가 기록된 것만, 다이브당 같은 가중치. 하나도 없으면 nil.
    /// 프리다이빙 세션은 가스를 쓰지 않으므로 제외한다(최대 수심 통계와 같은 판정).
    nonisolated static func averageSAC(_ logs: [DiveLog]) -> Double? {
        averageSAC(samples: logs.map(\.logbookStatSample))
    }

    /// 스쿠버 최대 수심(m, 저장 단위) — 스쿠버 로그만. 스쿠버 로그가 없거나 수심이 기록되지 않았으면 nil.
    ///
    /// v2.1 (2026-09-22, 전체 점검): 종전 Today 통계 카드는 `.max() ?? 0`으로, 프리다이빙 세션만 있는 사용자에게
    ///   '스쿠버 최대 수심 0.0 m'를 측정값처럼 찍었다. 스쿠버 다이빙이 없으면 값이 아니라 nil이다 — 칸을 그리지 않는다.
    ///   0.05 m 이하는 다른 화면(로그북 행·상세·공유 카드)과 같은 '수심 없음' 경계다.
    nonisolated static func scubaMaxDepthM(_ logs: [DiveLog]) -> Double? {
        scubaMaxDepthM(samples: logs.map(\.logbookStatSample))
    }

    // MARK: - Samples (v2.2 io — this app's logs + imported dives)

    nonisolated static func averageWaterTempC(samples: [LogbookStatSample]) -> Double? {
        let temps = samples.compactMap(\.waterTempAvg)
        guard !temps.isEmpty else { return nil }
        return temps.reduce(0, +) / Double(temps.count)
    }

    nonisolated static func averageSAC(samples: [LogbookStatSample]) -> Double? {
        let sacs = samples
            .filter(\.countsAsScuba)
            .compactMap(\.sac)
            .filter { $0 > DiveLogGasDisplay.unknownSACCeiling }
        guard !sacs.isEmpty else { return nil }
        return sacs.reduce(0, +) / Double(sacs.count)
    }

    nonisolated static func scubaMaxDepthM(samples: [LogbookStatSample]) -> Double? {
        let scubaMax = samples
            .filter(\.countsAsScuba)
            .map(\.maxDepth)
            .max()
        guard let scubaMax, scubaMax > 0.05 else { return nil }
        return scubaMax
    }

    /// 총 다이브 시간(초) — 모드 무관(종전 vm.totalDiveTime과 같은 합).
    nonisolated static func totalDiveTime(samples: [LogbookStatSample]) -> TimeInterval {
        samples.reduce(0) { $0 + $1.duration }
    }
}
