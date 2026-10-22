//
//  AppLog.swift
//  DiveComputer
//
//  v1.1.6+: 운영/진단 로그를 릴리스 콘솔에 남기지 않도록 DEBUG 전용으로 게이트
//    (출시 위생 + 개인정보 최소화). print(...) 대신 dlog(...)를 사용.
//    nonisolated이라 @MainActor 컨텍스트/Task.detached 어디서나 격리 경고 없이 호출 가능(Swift 6 대비).
//

import Foundation

@inline(__always) nonisolated func dlog(_ message: @autoclosure () -> String) {
    #if DEBUG
    print(message())
    #endif
}
