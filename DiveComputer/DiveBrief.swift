//
//  DiveBrief.swift
//  DiveComputer (iPhone)
//
//  Phase 5 (Pressure Slate §C-3): Plan → Watch 다이브 브리프 — 버전드 스냅샷 계약 v1.
//  ⚠️ 이 파일은 `watch Watch App/DiveBrief.swift`와 **바이트 동일 계약**이어야 한다
//  (필드명·타입·CodingKeys·인코딩 전략). 변경 시 양쪽 동시 수정 + 코덱 테스트 갱신.
//
//  원칙(승인 명세):
//  - 다이빙 **시작 전 스냅샷** — 진행 중 다이빙에는 절대 반영하지 않는다.
//  - 기존 pendingSettings/AppSettings 동기화와 **분리된 신규 채널**(WC 신규 메시지 타입만 추가).
//  - v1은 워치에서 **표시 전용**(Ready 브리핑 카드) — 설정 자동 적용 없음(가스/GF 변경은
//    감압 계산에 영향 — 자동 적용은 별도 승인 필요).
//  - alarmSnapshot은 v1 제외: 스쿠버 알람 임계는 사용자 설정이 아닌 엔진 상수(DiveThresholds).
//

import Foundation

struct DiveBrief: Codable, Equatable {
    static let currentVersion = 1
    /// 수신 측 유효 표시 창 — createdAt 이후 이 시간이 지나면 stale로 간주해 표시하지 않는다.
    static let displayTTL: TimeInterval = 24 * 3600

    var version: Int = DiveBrief.currentVersion
    let briefID: UUID
    let targetDepth: Double      // m (수신 측이 표시 단위 변환)
    let bottomTimeMin: Int
    let gasO2Percent: Int        // 21 = Air
    let gfLow: Int               // 생성 시점 conservativeLevel 스냅샷
    let gfHigh: Int
    let site: String?
    let createdAt: Date

    private enum CodingKeys: String, CodingKey {
        case version, briefID, targetDepth, bottomTimeMin, gasO2Percent, gfLow, gfHigh, site, createdAt
    }

    /// 결정적 인코딩 — 크로스 타깃/버전 안정성(날짜 = secondsSince1970 고정).
    func encoded() -> Data? {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        return try? enc.encode(self)
    }

    /// 버전 게이트 디코드 — P1-5: version 엄격 일치(==1) + 값 검증. 필드 의미가 달라졌을 수
    /// 있는 페이로드나 범위 밖 값을 아는 척 표시하지 않는다(보수 원칙).
    static func decoded(from data: Data) -> DiveBrief? {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        guard let brief = try? dec.decode(DiveBrief.self, from: data) else { return nil }
        guard brief.version == currentVersion, brief.isValid else { return nil }
        return brief
    }

    /// P1-5: 값 검증 — finite + 수심 1–100m, 시간 1–999min, O2 21–40%, GF 10–100(low ≤ high).
    var isValid: Bool {
        targetDepth.isFinite
            && (1.0...100.0).contains(targetDepth)
            && (1...999).contains(bottomTimeMin)
            && (21...40).contains(gasO2Percent)
            && (10...100).contains(gfLow)
            && (10...100).contains(gfHigh)
            && gfLow <= gfHigh
            && createdAt.timeIntervalSince1970.isFinite
    }

    /// 표시 유효성 — TTL 내 + 미래 시각 아님(시계 왜곡 방어는 24h 창으로 흡수).
    func isFresh(now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince(createdAt)
        return age >= -3600 && age <= DiveBrief.displayTTL
    }

    /// 계기 표기용 가스 라벨 (21% = AIR, 그 외 EANxx)
    var gasLabel: String {
        gasO2Percent <= 21 ? "AIR" : "EAN\(gasO2Percent)"
    }
}

/// P1 재검증 (2026-07-20): 수신 수락 판정 — 순수 함수(단위 테스트 대상).
/// tombstone(소비/정리된 briefID 재수락 금지) + clearedAt epoch(정리 시각 이전 createdAt 거부 —
/// 지연 transferUserInfo 복제·wipe/로그아웃 후 재등장 방지) + 시간 창(TTL 초과 과거·+1h 초과 미래 거부).
enum DiveBriefAcceptance {
    enum Verdict: Equatable {
        case accept
        case duplicateAck          // 동일 briefID 재전달 — 상태 불변, ack만 재전송
        case reject(String)
    }

    static func evaluate(brief: DiveBrief,
                         existing: DiveBrief?,
                         clearedAt: Date?,
                         consumedIDs: Set<UUID>,
                         now: Date = Date()) -> Verdict {
        let age = now.timeIntervalSince(brief.createdAt)
        guard age <= DiveBrief.displayTTL else { return .reject("stale createdAt (> TTL)") }
        guard age >= -3600 else { return .reject("future createdAt (> +1h)") }
        if consumedIDs.contains(brief.briefID) { return .reject("tombstoned briefID") }
        if let clearedAt, brief.createdAt <= clearedAt { return .reject("pre-clear epoch") }
        if let existing {
            if existing.briefID == brief.briefID { return .duplicateAck }
            if existing.createdAt > brief.createdAt { return .reject("out-of-order (older than held)") }
        }
        return .accept
    }
}
