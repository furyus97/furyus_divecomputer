import XCTest
@testable import watch_Watch_App

final class DepthPathSafetyTests: XCTestCase {

    func testCMNearAuthorizedLimitRequiresFallbackEvenBeforeStateTransition() {
        XCTAssertTrue(DepthSourceArbitration.cmRequiresFallback(
            state: .submergedDeep,
            depthMeters: 5.4,
            maximumDepthMeters: 6.0
        ))
        XCTAssertFalse(DepthSourceArbitration.cmRequiresFallback(
            state: .submergedDeep,
            depthMeters: 6.0,
            maximumDepthMeters: 40.0
        ))
    }

    func testCMPastLimitAndSensorErrorAlwaysRequireFallback() {
        XCTAssertTrue(DepthSourceArbitration.cmRequiresFallback(
            state: .pastMaxDepth,
            depthMeters: 6.0,
            maximumDepthMeters: 6.0
        ))
        XCTAssertTrue(DepthSourceArbitration.cmRequiresFallback(
            state: .sensorDepthError,
            depthMeters: nil,
            maximumDepthMeters: 6.0
        ))
    }

    func testAutoZeroDoesNotAdvanceOnRepeatedInterpolationTicks() {
        var config = DepthFilterConfig()
        config.autoZeroStabilizationSamples = 3  // 0.3s nominal stabilization
        let filter = DepthFilter(config: config)

        for _ in 0..<30 {
            filter.update(rawDepth: 2.0, dt: 0.1, isNewSensorSample: false)
        }
        XCTAssertFalse(filter.isAutoZeroStabilized)
        XCTAssertEqual(filter.currentSurfaceOffset, 0, accuracy: 0.0001)

        for _ in 0..<3 {
            filter.update(
                rawDepth: 2.0,
                dt: 0.1,
                isNewSensorSample: true,
                sensorSampleDt: 0.11
            )
        }
        XCTAssertTrue(filter.isAutoZeroStabilized)
        XCTAssertEqual(filter.currentSurfaceOffset, 2.0, accuracy: 0.001)
    }

    func testActiveDivePreventsColdLaunchDepthBeingAbsorbedAsOffset() {
        let filter = DepthFilter()
        filter.setDiveMode(true)
        for _ in 0..<40 {
            filter.update(
                rawDepth: 6.0,
                dt: 0.1,
                isNewSensorSample: true,
                sensorSampleDt: 0.1
            )
        }
        XCTAssertTrue(filter.isAutoZeroStabilized)
        XCTAssertEqual(filter.currentSurfaceOffset, 0, accuracy: 0.0001)
        XCTAssertGreaterThan(filter.internalDepth, 5.0)
    }

    func testDepthRateRemainsCorrectAcrossVariableIntervals() {
        var config = DepthFilterConfig()
        config.autoZeroEnabled = false
        config.rapidChangeThreshold = 0
        config.rapidChangeGain = 1
        config.outlierThreshold = 100
        let filter = DepthFilter(config: config)

        var depth = 10.0
        filter.update(rawDepth: depth, dt: 0.25)
        for _ in 0..<4 {
            depth += 0.25
            filter.update(rawDepth: depth, dt: 0.25)
        }
        for _ in 0..<10 {
            depth += 0.1
            filter.update(rawDepth: depth, dt: 0.1)
        }

        XCTAssertEqual(filter.depthRate, 1.0, accuracy: 0.02)
    }
}
