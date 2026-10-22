//
//  DecoReadingsValidity.swift
//  watch Watch App
//
//  수심을 오래 잃은 다이브의 NDL·TTS는 유효한 값이 아니다 — 순수 판정 (오너 결정 2026-10-09 "'--'로 표시").
//  수심이 멈춘 동안 조직은 멈춘 수심(대개 한계 값)으로 적산된다. 센서가 돌아오면 화면은 다시 초록 NDL을 그리지만
//  그 값은 실제 수심에서 쌓였어야 할 질소를 모른다. 그래서 수심 상실의 누적 시간이 임계(DiveThresholds.depthLossInvalidatesDecoAfterSec)에
//  닿으면 그 다이브의 NDL·TTS는 끝까지 '--'다.
//  표시만 바꾼다 — 엔진 입력·조직 적산·알람(참인 하한이라 계속 울린다)·DECO 칩·STOP AT·정지 카드·로그·비행금지는 그대로다.
//

import Foundation

nonisolated enum DecoReadingsValidity {

    /// 이번 틱에 수심 상실 시간으로 셀 것인가.
    ///   · sensorUnavailable — DiveTickPlanner.sensorStatus == .unavailable (다이브 중·실센서·surfacing/출수 확정 완화 제외, SENSOR LOST와 같은 판정).
    ///   · depthInWater — 멈춘 수심이 재하강 문턱(1.2 m) 위다. 갑판에서 무장한 다이브나 벽에서 팔이 물 밖인 수면의 센서 침묵은 세지 않는다.
    static func countsAsDepthLoss(sensorUnavailable: Bool, depthMeters: Double) -> Bool {
        sensorUnavailable && (depthMeters.isNaN || depthMeters > DiveThresholds.reDescentDepth)
    }

    /// 수심 상실의 누적과 지금 이어지는 한 번의 상실.
    struct Loss: Equatable {
        var cumulative: Double = 0
        var episode: Double = 0
    }

    /// 이번 틱을 더한다 — 실제 경과 시간(상한 10 s: AOD 정지 뒤 한 번에 큰 틱이 와도 한 틱이 60 s를 채우지 않게).
    /// 한 번의 상실(이어진 counts 구간)은 depthLossEpisodeMinSec(30 s)에 닿는 순간 전체가 누적에 들어가고 그 뒤로는 틱마다 들어간다.
    /// 그보다 짧게 끝난 상실은 세지 않는다 — 느리지만 계속 흐르는 HealthKit 스트림(35~45 s에 하나)이 5~15 s 조각으로 래치를 채우지 않게.
    static func advanced(_ loss: Loss, tickSeconds: Double, counts: Bool) -> Loss {
        guard counts, tickSeconds.isFinite, tickSeconds > 0 else { return Loss(cumulative: loss.cumulative, episode: 0) }
        let step = min(tickSeconds, 10)
        let episode = loss.episode + step
        let minimum = DiveThresholds.depthLossEpisodeMinSec
        if loss.episode >= minimum { return Loss(cumulative: loss.cumulative + step, episode: episode) }
        if episode >= minimum { return Loss(cumulative: loss.cumulative + episode, episode: episode) }
        return Loss(cumulative: loss.cumulative, episode: episode)
    }

    /// 다이브가 재개될 때 더한다: 센서 상실 hold와 앱이 죽어 있던 구간 — 수심을 모른 채 한 번에 적산되는 가장 긴 상실이다.
    /// 틱의 10 s 상한을 거치지 않는다(한 번에 수 분이 들어오는 것이 이 값의 요점이다). 에피소드 최소 시간은 그대로 적용한다.
    static func afterBlindInterval(_ loss: Loss, blindSeconds: Double) -> Loss {
        guard blindSeconds.isFinite, blindSeconds >= DiveThresholds.depthLossEpisodeMinSec else { return loss }
        return Loss(cumulative: loss.cumulative + blindSeconds, episode: 0)
    }

    static func isInvalid(accumulatedLossSeconds: Double) -> Bool {
        accumulatedLossSeconds >= DiveThresholds.depthLossInvalidatesDecoAfterSec
    }
}
