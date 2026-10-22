//
//  DiveLogTimeZone.swift
//  watch Watch App
//
//  2.2 (lane timezone, 오너 결정 §8): 워치 모델의 평평한 시간대 필드 ↔ DiveTimeZoneStamp(공유 폴더 SurfaceWidgetKit).
//  세 필드를 한 값으로 읽고 쓰는 다리만 둔다 — 새 경로가 필드 하나만 옮기다 셋이 어긋나는 일이 없게.
//

import Foundation

extension DiveLog {
    /// 페이로드의 시간대 기록(세 필드를 한 값으로).
    nonisolated var timeZoneStamp: DiveTimeZoneStamp {
        get { DiveTimeZoneStamp(identifier: timeZoneIdentifier, utcOffsetSeconds: utcOffsetSeconds, source: timeZoneSource) }
        set {
            timeZoneIdentifier = newValue.identifier
            utcOffsetSeconds = newValue.utcOffsetSeconds
            timeZoneSource = newValue.source
        }
    }

    /// transferUserInfo 요약(diveSummary) 딕셔너리에 싣는 시간대 키 — plist 허용 타입만(String·Int), 모르면 키 자체를
    ///   생략한다(nil을 `as Any`로 넣으면 NSNull이 되어 transferUserInfo가 예외를 던진다 — v1.1.2 사건). 두 요약 빌더가 공유한다.
    nonisolated var summaryTimeZoneFields: [String: Any] {
        var out: [String: Any] = [:]
        if let v = timeZoneIdentifier { out["timeZoneIdentifier"] = v }
        if let v = utcOffsetSeconds { out["utcOffsetSeconds"] = v }
        if let v = timeZoneSource { out["timeZoneSource"] = v.rawValue }
        return out
    }
}

#if os(watchOS)
extension DiveLogRecord {
    /// 레코드의 시간대 기록. 출처 문자열이 모르는 값이면 nil(관대하게).
    var timeZoneStamp: DiveTimeZoneStamp {
        get {
            DiveTimeZoneStamp(identifier: timeZoneIdentifier,
                              utcOffsetSeconds: utcOffsetSeconds,
                              source: DiveTimeZoneSource.tolerant(timeZoneSource))
        }
        set {
            timeZoneIdentifier = newValue.identifier
            utcOffsetSeconds = newValue.utcOffsetSeconds
            timeZoneSource = newValue.source?.rawValue
        }
    }

    /// 이 레코드를 적을 시간대 — 알면 다이브 현지, 모르면 이 워치(DiveLocalTime 규칙). 로그북·상세가 이 값을 쓴다.
    var displayTimeZone: TimeZone { DiveLocalTime.displayZone(timeZoneStamp) }
}
#endif
