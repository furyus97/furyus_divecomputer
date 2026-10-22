//
//  DepthTestHooks.swift
//  watch Watch App
//
//  수영장 시험 훅 — DEBUG 빌드에만 존재한다. 5 m 수영장에서 권한 한계(약 6 m) 너머의 수심 경로를 재현하고,
//  워크아웃이 HealthKit 수심의 필요조건인지, 쿼리 재실행이 샘플을 당겨 오는지를 잰다.
//  실측 CoreMotion 수심을 버리는 코드라 출시 바이너리에 들어가면 안 된다 — 이 파일 전체가 #if DEBUG 안에 있고,
//  다른 파일의 호출부도 전부 #if DEBUG 안에 있다(DepthTestHooksTests).
//  상태는 메모리에만 둔다. 앱을 다시 실행하면 실행 인자로 다시 켜지 않는 한 모두 꺼진다.
//

#if DEBUG
import Foundation
import Combine

@MainActor
final class DepthTestHooks: ObservableObject {

    static let shared = DepthTestHooks(arguments: ProcessInfo.processInfo.arguments)

    // 실행 인자 이름 — 시뮬레이터에서 설정 화면을 거치지 않고 켤 때 쓴다(값 YES).
    static let cmLimitArgument = "-DepthTestCMLimit2m"
    static let skipWorkoutArgument = "-DepthTestSkipWorkout"
    static let forcePumpArgument = "-DepthTestForcePump"

    // 켜져 있는 동안 히어로의 원인 칩 — 실측 CoreMotion 수심을 버리고 있다는 것을 화면이 늘 말한다.
    static let cmLimitChipCode = "TEST 2M"
    static let cmLimitChipIcon = "testtube.2"

    // (a) CoreMotion 한계를 2 m로 줄인다(DepthTestCMLimit). 다이브가 끝나면(stopDiveWorkout) 꺼진다.
    @Published var cmLimit2m: Bool
    // (b) 워크아웃 세션을 만들지 않는다 — 수심 리더와 펌프만 돈다.
    @Published var skipWorkout: Bool
    // (c) 얕은 물에서도 HealthKit이 필요하다고 보고 펌프를 돌린다 — 재실행당 샘플 유무와 지연을 잰다.
    @Published var forcePump: Bool

    init(arguments: [String]) {
        cmLimit2m = Self.flag(Self.cmLimitArgument, in: arguments)
        skipWorkout = Self.flag(Self.skipWorkoutArgument, in: arguments)
        forcePump = Self.flag(Self.forcePumpArgument, in: arguments)
    }

    // `-이름 YES` 형태의 실행 인자 하나를 읽는다. 값이 없거나 YES/1/true가 아니면 꺼짐.
    nonisolated static func flag(_ name: String, in arguments: [String]) -> Bool {
        guard let i = arguments.firstIndex(of: name), i + 1 < arguments.count else { return false }
        return ["YES", "yes", "1", "true", "TRUE"].contains(arguments[i + 1])
    }

    // 다이브가 끝났다 — CM 한계 시험을 끈다. 켠 채로 두면 다음 다이브가 모르는 사이 실측 수심을 버린다.
    func diveEnded() {
        if cmLimit2m { cmLimit2m = false }
    }
}

// CoreMotion 측정 하나를 '한계가 2 m인 CoreMotion'의 측정으로 바꾼다 — 실제 6 m 한계의 모양을 2 m에 옮긴 것.
// 보고 최대 수심 = 2 m(그래서 한계 대역은 1.8 m부터), 2 m 이상은 한계 초과 상태, 2.2 m(110 %) 너머는 수심 없음 + 센서 오류.
// 수심이 없는 측정(물 밖 등)은 상태를 그대로 두고 최대 수심만 바꾼다 — 최대가 측정마다 오가지 않게.
// 압력은 실측 그대로 넘긴다(진단 기록 전용 — 시험이 바꾸는 것은 수심과 상태뿐이다).
enum DepthTestCMLimit {
    static let limitMeters = 2.0
    static let noDepthBeyondMeters = 2.2

    static func apply(_ update: CMDepthMeasurementUpdate) -> CMDepthMeasurementUpdate {
        guard let depth = update.depthMeters, depth.isFinite else {
            return CMDepthMeasurementUpdate(depthMeters: update.depthMeters, state: update.state,
                                            maximumDepthMeters: limitMeters, measuredAt: update.measuredAt,
                                            pressureKPa: update.pressureKPa)
        }
        if depth > noDepthBeyondMeters {
            return CMDepthMeasurementUpdate(depthMeters: nil, state: .sensorDepthError,
                                            maximumDepthMeters: limitMeters, measuredAt: update.measuredAt,
                                            pressureKPa: update.pressureKPa)
        }
        let state: CMDepthLimitState = depth >= limitMeters ? .pastMaxDepth : update.state
        return CMDepthMeasurementUpdate(depthMeters: depth, state: state,
                                        maximumDepthMeters: limitMeters, measuredAt: update.measuredAt,
                                        pressureKPa: update.pressureKPa)
    }
}
#endif
