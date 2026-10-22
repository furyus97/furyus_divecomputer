//
//  DiveTimeZoneStamp.swift
//  SurfaceWidgetKit — 아이폰 앱·NoFlyWidget·워치 앱·DiveCoreComplications 네 타깃이 함께 컴파일하는 공유 폴더.
//
//  2.2 (lane timezone, 오너 결정 2026-09-27 §8): 다이브의 **시간대 기록** — 데이터 모델 부분.
//  표시 규칙은 DiveLocalTime.swift(같은 폴더)에 있다.
//
//  ━━━ 규칙 ━━━
//  - 절대 시각(Date)은 그대로 둔다(정렬·수면 휴식·비행금지 계산은 전부 절대 시각이다). 시간대는 **표시 전용** 옆 정보다.
//  - 다이브 시작 시 기록한 기기가 자기 시간대(IANA 식별자 + 그 순간의 UTC 오프셋)를 적는다. 절대 시각 + 오프셋이 곧
//    '표시용 현지 다이브 시각'이다 — 별도 문자열 사본을 두면 두 사본이 어긋날 수 있어 두지 않는다.
//  - 모르면 추측하지 않는다. 오프셋 없는 가져오기 파일은 nil. 2.2 이전 로그만 업데이트 후 처음 본 기기의 시간대로
//    **한 번** 고정하고 `inferredAtMigration`으로 적는다 — 사용자가 지금 보고 있는 시각을 보존하는 방향(§8 마지막 항).
//  - 모델은 세 필드(timeZoneIdentifier · utcOffsetSeconds · timeZoneSource)를 평평하게 저장한다. 새 필드를 디코드하는
//    쪽은 모두 decodeIfPresent이고, 출처는 문자열로 읽어 모르는 값이면 nil이다(던지면 로그 전체를 잃는다).
//

import Foundation

// MARK: - Source

/// 다이브 시간대 기록의 출처. 원시값은 영속·전송 문자열이다 — **바꾸지 말 것.**
nonisolated enum DiveTimeZoneSource: String, Codable, CaseIterable, Sendable {
    /// 다이브를 기록한 기기가 다이브(세션) 시작 시 자기 시간대를 적었다.
    case recordedAtDive
    /// 가져온 파일의 datetime에 UTC 오프셋이 있었다(식별자는 없다).
    case importedFromFile
    /// 2.2 이전에 저장된 로그 — 업데이트 후 처음 본 기기의 시간대로 한 번 추정해 고정했다(절대 시각은 그대로).
    case inferredAtMigration

    /// 신뢰 순위 — 높을수록 실제 다이브 현지에 가깝다. 병합은 높은 쪽을 남긴다.
    var trustRank: Int {
        switch self {
        case .recordedAtDive: return 3
        case .importedFromFile: return 2
        case .inferredAtMigration: return 1
        }
    }

    /// 관대한 해석 — 모르는 원시값(미래 버전)은 nil. 디코드가 던지지 않게 해서 로그 전체를 잃지 않는다.
    static func tolerant(_ raw: String?) -> DiveTimeZoneSource? {
        raw.flatMap { DiveTimeZoneSource(rawValue: $0) }
    }
}

// MARK: - Stamp

/// 한 다이브의 시간대 기록. 모델은 세 필드를 평평하게 저장하고(CloudKit·SwiftData·WatchConnectivity 딕셔너리와
/// 맞추기 쉽게), 계산은 이 값 타입으로 한다.
nonisolated struct DiveTimeZoneStamp: Codable, Equatable, Sendable {
    /// IANA 식별자(예: "Asia/Makassar"). 가져온 다이브에는 없다.
    var identifier: String?
    /// 다이브 시작 순간의 UTC 오프셋(초). 예: UTC+8 → 28800.
    var utcOffsetSeconds: Int?
    /// 출처. nil = 모름(구 데이터 또는 미래 버전의 출처).
    var source: DiveTimeZoneSource?

    init(identifier: String? = nil, utcOffsetSeconds: Int? = nil, source: DiveTimeZoneSource? = nil) {
        self.identifier = identifier
        self.utcOffsetSeconds = utcOffsetSeconds
        self.source = source
    }

    static let unknown = DiveTimeZoneStamp()

    /// `date` 순간의 `zone`을 기록한다 — 오프셋은 그 순간의 값(서머타임 반영).
    static func capture(at date: Date, zone: TimeZone = .current, source: DiveTimeZoneSource) -> DiveTimeZoneStamp {
        DiveTimeZoneStamp(identifier: zone.identifier,
                          utcOffsetSeconds: zone.secondsFromGMT(for: date),
                          source: source)
    }

    /// TimeZone(secondsFromGMT:)이 받는 범위(±18 h) 안의 오프셋만 유효하다.
    static func isValidOffset(_ seconds: Int) -> Bool { abs(seconds) <= 18 * 3600 }

    /// 표시용 시간대. **오프셋 우선** — 다이브 당시 실제로 적용된 값이다. 없으면 식별자, 둘 다 못 쓰면 nil(모름).
    var timeZone: TimeZone? {
        if let off = utcOffsetSeconds, Self.isValidOffset(off), let tz = TimeZone(secondsFromGMT: off) {
            return tz
        }
        if let id = identifier, !id.isEmpty, let tz = TimeZone(identifier: id) {
            return tz
        }
        return nil
    }

    /// 시간대를 아는가(표시에 쓸 수 있는 오프셋이나 식별자가 있는가).
    var isKnown: Bool { timeZone != nil }

    /// 두 기록 중 더 믿을 만한 쪽. 모르는 쪽은 지지 않고, 같은 순위면 **기존 값**을 지킨다 —
    /// 워치 재전송·iCloud 병합의 도착 순서로 찍힌 시각이 바뀌지 않게.
    static func preferred(existing: DiveTimeZoneStamp, incoming: DiveTimeZoneStamp) -> DiveTimeZoneStamp {
        guard incoming.isKnown else { return existing }
        guard existing.isKnown else { return incoming }
        let a = existing.source?.trustRank ?? 0
        let b = incoming.source?.trustRank ?? 0
        return b > a ? incoming : existing
    }

    /// 2.2 이전 데이터의 **1회 고정** — 이미 아는 기록은 그대로 두고, 모르면 `zone`(이 기기의 지금 시간대)을 그 다이브
    ///   시작 순간의 오프셋과 함께 **추정**으로 적는다(inferredAtMigration). 절대 시각은 건드리지 않는다.
    ///   멱등이다 — 한 번 적힌 기록은 다시 적히지 않으므로, 여러 번 불려도 처음 본 기기의 시간대가 남는다.
    ///   왜 추정을 적는가: 비워 두면 표시가 '지금 이 기기의 시간대'를 따라가, 사용자가 여행을 떠나는 순간 지금 보고 있는
    ///   과거 다이브 시각이 바뀐다. 오너 결정 §8 마지막 항 — '현재 표시 시각을 최대한 보존하는 방향'.
    static func stampingLegacy(_ stamp: DiveTimeZoneStamp, diveStart: Date, zone: TimeZone = .current) -> DiveTimeZoneStamp {
        stamp.isKnown ? stamp : .capture(at: diveStart, zone: zone, source: .inferredAtMigration)
    }

    private enum CodingKeys: String, CodingKey { case identifier, utcOffsetSeconds, source }

    /// 모든 필드 decodeIfPresent — 출처는 문자열로 읽어 모르는 값이면 nil(던지지 않는다).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        identifier = try? c.decodeIfPresent(String.self, forKey: .identifier)
        utcOffsetSeconds = try? c.decodeIfPresent(Int.self, forKey: .utcOffsetSeconds)
        source = DiveTimeZoneSource.tolerant(try? c.decodeIfPresent(String.self, forKey: .source))
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(identifier, forKey: .identifier)
        try c.encodeIfPresent(utcOffsetSeconds, forKey: .utcOffsetSeconds)
        try c.encodeIfPresent(source?.rawValue, forKey: .source)
    }
}
