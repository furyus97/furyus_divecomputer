//
//  PowerPolicyManager.swift
//  DiveComputer
//
//  수심 보간 타이머의 전력 정책 관리
//  상태별 타이머 주기: diving=10Hz, surface=5Hz, aod=2Hz, lowPower=1Hz
//

import Foundation
import Combine

#if os(watchOS)

/// 전력 상태 — 보간 타이머 주기 결정
/// 수심 변화율에 따라 divingStable(4Hz)과 diving(10Hz) 자동 전환
enum PowerState: String, Equatable {
    case diving       // 다이빙 중 — 수심 변화 감지 시 최대 정밀도
    case divingStable // 다이빙 중 — 수심 안정 시 CPU 절감
    case surface      // 수면 모니터링
    case aod          // Always-On Display (손목 내림)
    case lowPower     // 저전력 모드

    /// 보간 타이머 주기 (초)
    var timerInterval: TimeInterval {
        switch self {
        case .diving:       return 0.1    // 10Hz (수심 변화 중)
        case .divingStable: return 0.25   // 4Hz (수심 안정)
        case .surface:      return 0.2    // 5Hz
        case .aod:          return 0.5    // 2Hz
        case .lowPower:     return 1.0    // 1Hz
        }
    }
}

/// 전력 정책 관리자 — 현재 상태에 따라 적절한 타이머 주기를 결정
/// ★ v1.1: @MainActor 적용
@MainActor
class PowerPolicyManager: ObservableObject {

    @Published private(set) var currentState: PowerState = .surface
    @Published private(set) var timerInterval: TimeInterval = PowerState.surface.timerInterval

    /// 상태 업데이트 — DiveMainView에서 호출
    /// - Parameters:
    ///   - isDiving: 다이빙 중 여부
    ///   - isLuminanceReduced: AOD 모드 여부 (Environment\.isLuminanceReduced)
    ///   - isLowPowerMode: 시스템 저전력 모드 여부
    ///   - depthChangeRate: 수심 변화율 (m/s, 양수=하강). 0.05 미만이면 안정 상태.
    func update(isDiving: Bool, isLuminanceReduced: Bool,
                isLowPowerMode: Bool = false, depthChangeRate: Double = 0.0) {
        let newState: PowerState
        if isDiving {
            // 다이빙 중에는 AOD/저전력에서도 최소 divingStable(4Hz) 유지
            // 2Hz(AOD)는 상승속도 알람 신뢰도가 부족 — 안전-critical 데이터 보장
            if isLowPowerMode {
                newState = .divingStable  // 다이빙 중 저전력 → 최소 4Hz (상승속도 알람 보장)
            } else if isLuminanceReduced {
                newState = .divingStable  // 다이빙 중 AOD → 최소 4Hz (이전: 2Hz, 불충분)
            } else {
                // v5 r (2026-05-29): 비대칭 히스테리시스 — 매 tick 호출 시 0.05 경계에서 4Hz↔10Hz 토글로
                //   보간 타이머가 매초 재시작되던 문제 방지. stable 진입은 <0.05, diving 복귀는 >0.10.
                let r = abs(depthChangeRate)
                if currentState == .divingStable {
                    newState = (r > 0.10) ? .diving : .divingStable   // 안정 유지: 0.10 초과해야 10Hz 복귀
                } else {
                    newState = (r < 0.05) ? .divingStable : .diving    // 활동 중: 0.05 미만이어야 4Hz 진입
                }
            }
        } else {
            if isLowPowerMode {
                newState = .lowPower
            } else if isLuminanceReduced {
                newState = .aod
            } else {
                newState = .surface
            }
        }

        guard newState != currentState else { return }
        currentState = newState
        timerInterval = newState.timerInterval
    }
}

#endif
