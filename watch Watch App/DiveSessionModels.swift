//
//  DiveSessionModels.swift
//  watch Watch App
//
//  다이브 화면/세션 값 타입 — 화면 열거형, 로그 항목, 세션 스냅샷, 감압 상태.
//
//  v1.1.7 (2026-09 구조 정리): DiveMainView.swift(8,377줄)에 함께 선언돼 있던 값 타입들을 분리.
//    DecompressionState는 DecoEngine이 반환하는 도메인 타입인데 화면 파일에 있었다.
//    파일 이동일 뿐 접근수준·동작은 불변.
//

import Foundation

#if os(watchOS)

enum DiveScreen: Int {
    case main = 0       // 메인 다이빙 화면 (수심, NDL, 시간)
    case compass = 1    // 나침반
    case stats = 2      // 통계
    case tissue = 3     // 조직 부하
}

/// 중앙 뷰 영역에서 어떤 컨텐츠를 표시할지 결정하는 모드
/// if/else 분기 대신 opacity로 전환하여 SwiftUI 뷰 겹침 방지
/// NOTE: 안전정지는 중앙 영역이 아닌 하단 푸터에 표시됨
enum CenterViewMode {
    case depth          // 일반 수심 표시
    case deco           // 감압 정지
    case surfaceInterval // 수면 휴식
    case decoViolation  // 감압 위반 락아웃
}

struct LogEntry: Identifiable, Codable {
    let id: UUID
    let date: Date
    let message: String

    init(_ message: String, date: Date = Date()) {
        self.id = UUID()
        self.date = date
        self.message = message
    }
}

struct DiveSession: Codable {
    let startedAt: Date
    var endedAt: Date?
    var maxDepth: Double
    var log: [LogEntry]
}

struct DecompressionState {
    var tissuesPN2: [Double]            // bar
    var ceiling: Double                 // meters
    var ndlMinutes: Int                 // minutes
    var decoRequired: Bool              // bool
    /// v1.1.7 (2026-09 감사 P1): 이 틱 이후의 GF-Low 앵커(래치된 첫 정지 수심, m). 0 = 미래치.
    ///   호출부가 다음 틱에 다시 넘겨야 정석 Baker GF가 성립한다.
    var gfAnchorDepthM: Double = 0
}

#endif
