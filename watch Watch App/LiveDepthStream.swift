//
//  LiveDepthStream.swift
//  watch Watch App
//
//  10Hz 실시간 수심 스트림 — DiveViewModel에서 분리한 전용 ObservableObject.
//
//  v1.1.7 (2026-09 성능): 이 세 값은 DiveViewModel의 @Published였다. ObservableObject는
//    프로퍼티 단위 구독이 없어 어떤 @Published가 바뀌든 그 객체를 관찰하는 뷰의 body 전체가
//    무효화된다. DiveMainView는 @StateObject로 DiveViewModel을 관찰하므로, 100ms 스트림이
//    다이브 내내 8,000줄 뷰의 body를 재평가시켰다 — 시뮬레이터 실측 **초당 6회**.
//    (스쿠버 경로는 이 값들을 body에서 읽지도 않는다. 계기 화면은 tick1s가 1Hz로 만드는
//     DiveDisplayData 값 스냅샷과 PresentationThrottle을 통해 갱신된다.)
//
//    분리 후 DiveViewModel은 이 객체를 '관찰하지 않고' 소유만 하므로(let, @Published 아님)
//    10Hz 쓰기가 DiveMainView를 무효화하지 않는다. 10Hz 갱신이 실제로 필요한 화면만
//    @ObservedObject로 직접 관찰한다.
//
//  ⚠️ 값 자체는 그대로다 — 센서 파이프라인·임계·감압 입력에 변화 없음.
//

import Foundation
import Combine

#if os(watchOS)

@MainActor
final class LiveDepthStream: ObservableObject {
    /// 표시용 수심 (surface snap 적용)
    @Published var depth: Double = 0.0
    /// 계산용 수심 (Kalman 출력, 히스테리시스 없음) — 감압/최대수심/상승률 입력
    @Published var calcDepth: Double = 0.0
    /// v4.0.8 (audit fix S1): ceiling 알람 전용 — surface snap 비적용 Kalman 출력
    @Published var bypassDepth: Double = 0.0
}

#endif
