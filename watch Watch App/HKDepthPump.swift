//
//  HKDepthPump.swift
//  watch Watch App
//
//  HealthKit 수심 쿼리를 언제 다시 실행할 것인가 — 순수 판정.
//  권한 한계(약 6 m) 아래의 수심 샘플이 들어오는 것이 현장 기록으로 확인된 길은 앵커 쿼리의 재실행뿐이다.
//  재실행이 드물면 수심 숫자가 그 주기로만 바뀐다.
//  워크아웃 상태는 입력이 아니다 — 수심 표시는 워크아웃 시작의 성패에 달려 있으면 안 된다.
//

import Foundation

nonisolated enum HKDepthPump {

    // MARK: - 주기 (이 파일 한 곳에만 둔다)

    // 판정 타이머의 주기. 재실행 간격보다 짧아야 배달 직후의 다음 재실행이 한 주기씩 밀리지 않는다.
    static let tickInterval: TimeInterval = 1
    // 재실행 사이의 최소 간격.
    static let requeryInterval: TimeInterval = 2
    // 빈 재실행이 이어질 때의 간격. 멈추지는 않는다 — 값이 다시 오기 시작하면 그 재실행이 가져온다.
    static let backoffInterval: TimeInterval = 5
    static let backoffAfterEmptyRequeries = 10
    // 이 안에 새 측정이 왔으면 스트림이 스스로 흐르고 있다. 그때 쿼리를 끊으면 흐름을 방해한다.
    static let deliveryQuietSeconds: TimeInterval = 2
    // CoreMotion이 이만큼 수심을 주지 않으면 HealthKit이 필요하다.
    static let cmSilenceSeconds: TimeInterval = 2
    // 한계 대역(5.4 m)에 닿기 전부터 돌려 둔다 — 넘어선 뒤에 시작하면 첫 값까지 수심이 멈춘다.
    static let warmUpDepth: Double = 4.0
    // 타이머 지터로 간격이 조금 모자라도 그 틱에서 실행한다. 없으면 2초 간격이 3초가 된다.
    static let tickTolerance: TimeInterval = 0.25
    // 방금 실행한 쿼리의 첫 결과를 기다리는 한도(기본). 결과가 오기 전에 끊으면 아무 값도 받지 못한다.
    static let initialResultsTimeout: TimeInterval = 10
    // 기다림을 늘리는 상한. 첫 결과가 늘 기본 한도보다 늦게 오면, 고정 한도는 모든 쿼리를 결과 전에 끊는다
    // (멈춘 쿼리의 결과는 버려진다) — 그래서 한도에 걸린 쿼리가 이어지면 늘리고, 실제 응답 시간에 맞춘다.
    static let maxInitialResultsTimeout: TimeInterval = 30

    // MARK: - 판정

    enum Skip: String, Equatable {
        case notDiving, noDepthCapture, healthKitOff, debugMode, outOfWater, cmCovers, recentDelivery, tooSoon, awaitingResults
    }

    enum Decision: Equatable {
        case requery
        case skip(Skip)

        var diagText: String {
            switch self {
            case .requery: return "requery"
            case .skip(let s): return "skip_\(s.rawValue)"
            }
        }
    }

    struct Input: Equatable {
        var diveActive: Bool
        var healthKitEnabled: Bool
        var debugMode: Bool
        // CoreMotion이 지금 물 밖을 능동 보고한다. 물 밖에는 받을 수심이 없다.
        var cmReportsOutOfWater: Bool
        var cmRequiresFallback: Bool
        // 마지막 CoreMotion 수심 뒤 흐른 시간. 받은 적이 없으면 무한대.
        var secondsSinceCMDepth: TimeInterval
        var latestCMDepth: Double?
        // 새 HealthKit 측정을 마지막으로 받은 뒤 흐른 시간.
        var secondsSinceLastDelivery: TimeInterval
        // 수심 쿼리의 실행을 마지막으로 시도한 뒤 흐른 시간(펌프의 재실행이든 처음 실행이든).
        var secondsSinceLastRequery: TimeInterval
        var consecutiveEmptyRequeries: Int
        // 지금 쿼리가 아직 첫 결과를 돌려주지 않았다.
        var initialResultsPending: Bool
        // 그 첫 결과를 기다리는 한도(resultsWait). 기본은 initialResultsTimeout.
        var initialResultsWait: TimeInterval = HKDepthPump.initialResultsTimeout
        // 이 다이브가 HealthKit 수심을 쓰는가 — 수심 하드웨어가 있고, 수심을 기록하는 종목이다(스쿠버 · 수심 종목 프리다이브).
        // 아니면 받을 수 있는 수심이 없어 재실행이 아무것도 가져오지 못한다(STA, 수심 센서 없는 워치).
        var depthCaptureWanted: Bool = true
        // 다이브 전 Ready가 무장돼 있고 물속 증거가 있다(다이브 화면이 계산한다). 권한 한계 아래에서 연 Ready는 HealthKit 말고는
        // 수심이 없어, 재실행이 없으면 1.2 m·10 s 자동 시작이 영영 서지 않는다. 쿼리 재실행뿐이다 — 워크아웃·잠금은 열지 않는다.
        var readyArmedInWater: Bool = false
    }

    // HealthKit 수심이 필요한가: CoreMotion이 한계 대역이거나, 수심을 주지 않거나, 한계에 다가가고 있다.
    static func needsHK(cmRequiresFallback: Bool, secondsSinceCMDepth: TimeInterval, latestCMDepth: Double?) -> Bool {
        if cmRequiresFallback { return true }
        if !(secondsSinceCMDepth <= cmSilenceSeconds) { return true }
        guard let depth = latestCMDepth, depth.isFinite else { return false }
        return depth >= warmUpDepth
    }

    static func interval(consecutiveEmptyRequeries: Int) -> TimeInterval {
        consecutiveEmptyRequeries >= backoffAfterEmptyRequeries ? backoffInterval : requeryInterval
    }

    // 첫 결과를 기다리는 한도. 한도에 걸려 끊긴 쿼리가 이어지면 두 배씩(최대 30 s), 마지막으로 잰 응답 시간의 두 배는 기다린다.
    // 응답이 다시 빨라지면 기본(10 s)으로 돌아온다. 응답하지 않는 쿼리도 최대 30 s마다 다시 실행한다.
    static func resultsWait(timeoutsInARow: Int, lastResultLatency: TimeInterval?) -> TimeInterval {
        let grown = initialResultsTimeout * pow(2.0, Double(min(max(timeoutsInARow, 0), 4)))
        var learned: TimeInterval = 0
        if let latency = lastResultLatency, latency.isFinite, latency > 0 { learned = latency * 2 }
        return min(maxInitialResultsTimeout, max(initialResultsTimeout, grown, learned))
    }

    static func decide(_ i: Input) -> Decision {
        guard i.diveActive || i.readyArmedInWater else { return .skip(.notDiving) }
        guard i.depthCaptureWanted else { return .skip(.noDepthCapture) }
        guard i.healthKitEnabled else { return .skip(.healthKitOff) }
        guard !i.debugMode else { return .skip(.debugMode) }
        guard !i.cmReportsOutOfWater else { return .skip(.outOfWater) }
        guard needsHK(cmRequiresFallback: i.cmRequiresFallback,
                      secondsSinceCMDepth: i.secondsSinceCMDepth,
                      latestCMDepth: i.latestCMDepth) else { return .skip(.cmCovers) }
        guard !(i.secondsSinceLastDelivery <= deliveryQuietSeconds) else { return .skip(.recentDelivery) }
        let spacing = interval(consecutiveEmptyRequeries: i.consecutiveEmptyRequeries)
        if i.secondsSinceLastRequery < spacing - tickTolerance { return .skip(.tooSoon) }
        if i.initialResultsPending, i.secondsSinceLastRequery < i.initialResultsWait { return .skip(.awaitingResults) }
        return .requery
    }

    static func shouldRequery(_ i: Input) -> Bool {
        decide(i) == .requery
    }

    // MARK: - 재실행 기록

    // 재실행과 배달의 장부. 연속으로 빈 재실행 수(물러서기)와 최근 재실행 시각(워치독의 '펌프가 충분히 시도했는가')을 낸다.
    struct Ledger: Equatable {
        static let keptRequeries = 32

        private(set) var requeryTimes: [Date] = []
        private(set) var consecutiveEmpty = 0
        private(set) var awaitingDelivery = false
        private(set) var totalRequeries = 0
        private(set) var totalDeliveries = 0
        // 첫 결과를 주기 전에 다음 재실행으로 끊긴 쿼리가 몇 번 이어졌는가, 그리고 마지막으로 잰 첫 결과까지의 시간.
        private(set) var resultTimeoutsInARow = 0
        private(set) var lastResultLatency: TimeInterval?

        var lastRequeryAt: Date? { requeryTimes.last }

        // 지금 기다릴 한도(HKDepthPump.resultsWait).
        var resultsWait: TimeInterval {
            HKDepthPump.resultsWait(timeoutsInARow: resultTimeoutsInARow, lastResultLatency: lastResultLatency)
        }

        // 앞 재실행 뒤로 새 측정이 하나도 오지 않았으면 그 재실행은 비어 있었다.
        // replacingPendingQuery: 끊기는 쿼리가 아직 첫 결과를 주지 않았다(한도에 걸렸다).
        mutating func noteRequery(at now: Date, replacingPendingQuery: Bool = false) {
            if replacingPendingQuery { resultTimeoutsInARow += 1 }
            if awaitingDelivery { consecutiveEmpty += 1 }
            awaitingDelivery = true
            totalRequeries &+= 1
            requeryTimes.append(now)
            if requeryTimes.count > Self.keptRequeries {
                requeryTimes.removeFirst(requeryTimes.count - Self.keptRequeries)
            }
        }

        // 지금 쿼리가 첫 결과를 돌려줬다(샘플이 없거나 오류여도). 그 응답 시간이 다음 기다림의 기준이 된다.
        mutating func noteInitialResults(latency: TimeInterval) {
            resultTimeoutsInARow = 0
            lastResultLatency = latency.isFinite ? max(0, latency) : nil
        }

        // 새 측정이 왔다 — 물러선 간격을 되돌린다.
        mutating func noteDelivery() {
            consecutiveEmpty = 0
            awaitingDelivery = false
            totalDeliveries &+= 1
        }

        func requeries(since reference: Date) -> Int {
            requeryTimes.reduce(0) { $1 > reference ? $0 + 1 : $0 }
        }

        mutating func reset() {
            self = Ledger()
        }
    }
}
