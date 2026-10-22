//
//  WaterTemperatureEstimator.swift
//  DiveComputer
//
//  Created by 김주성 on 2/6/26.
//

import Foundation
import Combine

/// 수온 표시 클래스
/// v5 r (2026-05-29) 정정: Apple Watch Ultra는 CMWaterSubmersion 수온 센서가 있음.
///   실제 센서값이 도착하면(updateWithSensorTemperature) 그 값을 우선 사용하고,
///   센서 미지원 기종/데이터 없음일 때만 수심 기반 추정 또는 수동 입력으로 폴백.
///
/// 안정화 파이프라인 (v2):
///   rawModel → 5초 이동평균 → 0.3°C 데드존 → 1차 EMA(α=0.08) → estimatedTemperature
///                                                              → 2차 EMA(α=0.05) → 정수 히스테리시스(±0.7°, 5틱) → displayTemperatureInt
@MainActor
class WaterTemperatureEstimator: ObservableObject {

    // MARK: - Published Properties

    @Published var estimatedTemperature: Double = 24.0  // 현재 추정 수온 (°C) — min/max 추적용
    @Published var temperatureSource: String = "Estimated" // "Estimated", "Manual", "Sensor"

    // MARK: - Settings (사용자가 설정 가능)

    @Published var manualTemperature: Double? = nil      // 수동 입력 수온
    @Published var surfaceTemperature: Double = 24.0     // 표면 수온
    @Published var useManualTemperature: Bool = false    // 수동 입력 사용 여부

    // MARK: - Private Properties

    private let waterType: WaterType = .saltwater        // 해수/담수
    private var isInitialized: Bool = false               // 첫 업데이트 여부

    // ── 5초 이동평균 버퍼 (raw 모델 출력 안정화) ──
    private var rawBuffer: [Double] = []
    private let rawBufferSize: Int = 5                   // 5초분 (1Hz 호출 기준)

    // ── 데드존 필터: 0.3°C 미만 변화 무시 ──
    private var deadZoneTarget: Double = 24.0            // 데드존 통과 후 목표값
    private let deadZoneThreshold: Double = 0.3          // °C

    // ── EMA 스무딩 (데드존 통과 후) ──
    private var smoothedTemp: Double = 24.0              // 1차 EMA (계산/추적용)
    private var displaySmoothed: Double = 24.0           // 2차 EMA (표시 전용)
    private let tempSmoothingFactor: Double = 0.08       // 1차 EMA α (낮을수록 느리게 반응)
    private let displaySmoothingFactor: Double = 0.05    // 2차 EMA α (표시용, 더 느리게)

    // ── 정수 표시 히스테리시스 ──
    /// 표시용 안정화된 수온 (히스테리시스 적용)
    @Published var displayTemperatureInt: Int = 24       // 떨림 방지 정수 표시용
    private var lastDisplayedInt: Int = 24
    private var stableCounter: Int = 0                   // 안정화 카운터
    private let stableRequired: Int = 5                  // 5초 연속 유지 필요

    enum WaterType {
        case saltwater  // 해수
        case freshwater // 담수
    }

    // MARK: - Sensor Temperature (실제 센서 데이터)

    /// 실제 센서 수온 (HealthKit/CMWaterSubmersion에서 수신)
    /// nil이면 센서 데이터 없음 → 수심 기반 추정 사용
    private var lastSensorTemperature: Double? = nil
    private var lastSensorTempTime: Date = .distantPast

    /// 센서 수온 유효 시간 (이 시간 이후 센서 데이터가 없으면 추정으로 전환)
    private let sensorTempValidSeconds: TimeInterval = 30.0

    /// 실제 센서 수온 데이터 수신 (DiveSensorManager에서 호출)
    func updateWithSensorTemperature(_ tempCelsius: Double) {
        lastSensorTemperature = tempCelsius
        lastSensorTempTime = Date()
        feedRawValue(tempCelsius)
        temperatureSource = "Sensor"
    }

    /// 센서 수온이 유효한지 (최근 30초 이내 수신)
    var hasSensorTemperature: Bool {
        guard lastSensorTemperature != nil else { return false }
        return Date().timeIntervalSince(lastSensorTempTime) < sensorTempValidSeconds
    }

    // MARK: - Temperature Estimation

    /// 수온 업데이트 (수심과 다이빙 상태 기반)
    /// - 1Hz로 호출됨 (tick1s에서)
    /// - 실제 센서 데이터가 있으면 센서 우선, 없으면 수심 기반 추정
    func updateTemperature(depth: Double, isSubmerged: Bool) {
        // 수동 입력이 활성화되어 있으면 그 값 사용
        if useManualTemperature, let manual = manualTemperature {
            feedRawValue(manual)
            temperatureSource = "Manual"
            return
        }

        // 실제 센서 수온이 유효하면 추정 모델 건너뜀 (센서 데이터는 별도 경로로 주입)
        if hasSensorTemperature {
            // 센서 데이터가 이미 feedRawValue를 통해 주입된 상태
            // temperatureSource는 "Sensor"로 유지
            return
        }

        // 수중이 아니면 표면 온도
        guard isSubmerged && depth > 0.5 else {
            feedRawValue(surfaceTemperature)
            temperatureSource = "Estimated"
            return
        }

        // 수심 기반 온도 추정 (센서 데이터 없을 때 폴백)
        let modelOutput = estimateTemperatureAtDepth(depth)
        feedRawValue(modelOutput)
        temperatureSource = "Estimated"
    }

    // MARK: - Stabilization Pipeline

    /// Raw 값을 안정화 파이프라인에 투입
    private func feedRawValue(_ value: Double) {
        // 첫 업데이트: 즉시 초기화 (EMA 없이)
        if !isInitialized {
            isInitialized = true
            rawBuffer = Array(repeating: value, count: rawBufferSize)
            deadZoneTarget = value
            smoothedTemp = value
            displaySmoothed = value
            estimatedTemperature = value
            let intTemp = Int(value.rounded())
            lastDisplayedInt = intTemp
            displayTemperatureInt = intTemp
            return
        }

        // Step 1: 5초 이동평균 버퍼
        rawBuffer.append(value)
        if rawBuffer.count > rawBufferSize {
            rawBuffer.removeFirst()
        }
        let movingAvg = rawBuffer.reduce(0.0, +) / Double(rawBuffer.count)

        // Step 2: 데드존 필터 — 이동평균이 현재 목표에서 0.3°C 이상 벗어나야 목표 갱신
        if abs(movingAvg - deadZoneTarget) >= deadZoneThreshold {
            deadZoneTarget = movingAvg
        }
        // deadZoneTarget: 데드존을 통과한 안정적 목표값

        // Step 3: 1차 EMA (estimatedTemperature — 계산/min-max 추적용)
        smoothedTemp = tempSmoothingFactor * deadZoneTarget + (1.0 - tempSmoothingFactor) * smoothedTemp
        estimatedTemperature = smoothedTemp

        // Step 4: 2차 EMA (displaySmoothed — 표시 전용, 더 안정적)
        displaySmoothed = displaySmoothingFactor * smoothedTemp + (1.0 - displaySmoothingFactor) * displaySmoothed

        // Step 5: 정수 히스테리시스 — 표시값 변경에 ±0.7° 임계 + 5틱 연속 필요
        let candidateInt = Int(displaySmoothed.rounded())
        if candidateInt != lastDisplayedInt && abs(displaySmoothed - Double(lastDisplayedInt)) > 0.7 {
            stableCounter += 1
            if stableCounter >= stableRequired {
                lastDisplayedInt = candidateInt
                displayTemperatureInt = candidateInt
                stableCounter = 0
            }
        } else {
            stableCounter = 0
        }
    }

    /// 수심에 따른 수온 추정
    /// 일반적으로 수심이 깊어질수록 수온이 낮아짐
    private func estimateTemperatureAtDepth(_ depth: Double) -> Double {
        switch waterType {
        case .saltwater:
            // 해수: 표면 온도에서 시작하여 깊이에 따라 감소
            // 0-20m: 빠른 감소 (수온약층)
            // 20m+: 완만한 감소
            // 하한: 2°C (해수 빙점 ≈ -1.8°C, 2°C는 안전 마진 포함)
            if depth <= 20 {
                return max(2.0, surfaceTemperature - (depth * 0.3)) // 20m에서 약 -6°C
            } else {
                let thermoclineTemp = surfaceTemperature - 6.0
                let additionalDepth = depth - 20.0
                return max(2.0, thermoclineTemp - (additionalDepth * 0.1)) // 그 이후 완만한 감소
            }

        case .freshwater:
            // 담수: 4°C에서 최대 밀도 (겨울철 역전층)
            // 여름철 간단한 모델, 최소 0°C (담수 빙점)
            if depth <= 15 {
                return max(0.0, surfaceTemperature - (depth * 0.4))
            } else {
                return max(4.0, surfaceTemperature - 6.0 - ((depth - 15.0) * 0.2))
            }
        }
    }

    /// 수동 수온 설정
    func setManualTemperature(_ temp: Double) {
        manualTemperature = temp
        useManualTemperature = true
        estimatedTemperature = temp
        temperatureSource = "Manual"
    }

    /// 자동 추정으로 전환
    func useAutoEstimation() {
        useManualTemperature = false
        temperatureSource = "Estimated"
    }

    /// 표면 수온 보정 (다이빙 시작 전 실제 측정값 입력)
    func calibrateSurfaceTemperature(_ temp: Double) {
        surfaceTemperature = temp
        if !useManualTemperature {
            estimatedTemperature = temp
        }
    }

    /// 다이빙 간 내부 상태 리셋
    /// 이전 다이빙의 EMA/데드존 상태가 새 다이빙에 영향을 주는 것을 방지
    func reset() {
        let initial = surfaceTemperature
        isInitialized = false
        rawBuffer.removeAll()
        deadZoneTarget = initial
        smoothedTemp = initial
        displaySmoothed = initial
        estimatedTemperature = initial
        stableCounter = 0
        let intTemp = Int(initial.rounded())
        lastDisplayedInt = intTemp
        displayTemperatureInt = intTemp
        // 센서 수온 상태 리셋 (새 다이빙에서 다시 수신 대기)
        lastSensorTemperature = nil
        lastSensorTempTime = .distantPast
    }
}
