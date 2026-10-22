//
//  DiveLogTimeZone.swift
//  DiveComputer (iPhone)
//
//  2.2 (lane timezone, 오너 결정 §8): DiveLog의 평평한 시간대 필드 ↔ DiveTimeZoneStamp(공유 폴더 SurfaceWidgetKit).
//  세 필드를 한 값으로 읽고 쓰는 다리 — 병합·요약 스텁·CloudKit 게이트가 필드 하나만 옮기다 셋이 어긋나지 않게.
//

#if os(iOS)
import Foundation

extension DiveLog {
    /// 로그의 시간대 기록(세 필드를 한 값으로).
    nonisolated var timeZoneStamp: DiveTimeZoneStamp {
        get { DiveTimeZoneStamp(identifier: timeZoneIdentifier, utcOffsetSeconds: utcOffsetSeconds, source: timeZoneSource) }
        set {
            timeZoneIdentifier = newValue.identifier
            utcOffsetSeconds = newValue.utcOffsetSeconds
            timeZoneSource = newValue.source
        }
    }

    /// 이 로그를 적을 시간대 — 알면 다이브 현지, 모르면 이 기기(DiveLocalTime 규칙). 모든 다이브 시각 표시가 이 값을 쓴다.
    nonisolated var displayTimeZone: TimeZone { DiveLocalTime.displayZone(timeZoneStamp) }

    /// 워치의 transferUserInfo 요약(diveSummary) 딕셔너리에서 시간대를 읽는다 — 키가 없으면(구 워치 빌드) 모름.
    ///   워치 쪽 `DiveLog.summaryTimeZoneFields`와 같은 키 이름이다.
    nonisolated static func summaryTimeZone(_ message: [String: Any]) -> DiveTimeZoneStamp {
        DiveTimeZoneStamp(identifier: message["timeZoneIdentifier"] as? String,
                          utcOffsetSeconds: message["utcOffsetSeconds"] as? Int,
                          source: DiveTimeZoneSource.tolerant(message["timeZoneSource"] as? String))
    }
}

/// 2.2 (lane timezone): 상세 화면의 시간대 한 줄 — 찍힌 시각이 어느 시계인지 말해야 할 때만 붙인다.
///
/// - 시간대를 모르지만 가져온 파일의 벽시계를 보존했다(오프셋 없이 가져온 다이브) → '시간대 정보 없음 · 가져온 시각 그대로
///   표시'(항상, 리뷰 #2). 시각이 이 iPhone의 시간대로 다시 해석되지 않는다는 뜻이다.
/// - 시간대도 벽시계 기준도 모른다(그런 기록은 이제 로드 때 고정되므로 안전망) → '시간대 정보 없음 · 이 iPhone 시간으로 표시'.
/// - 앞선 버전 로그의 추정 시간대가 이 기기와 다르다 → '시간대 GMT+9 (추정)' — 다이브 현지라고 주장하지 않는다.
/// - 기록(또는 가져온 오프셋)이 이 기기와 다르다 → '다이브 현지 시각 (GMT+8)'.
/// - 이 기기와 같은 오프셋이면 붙이지 않는다(집에서 본 집 다이브에 소음을 더하지 않는다).
/// 목록 행에는 붙이지 않는다 — 행은 폭이 없다(잘림 금지 원칙). 상세가 설명한다.
enum DiveTimeZoneCaption {
    enum Kind: Equatable {
        case unknown
        /// 2.2 (lane timezone 리뷰 #2): 시간대는 모르고, 가져온 파일의 벽시계를 그대로 보인다.
        case unknownKeptAsImported
        case estimated(zoneLabel: String)
        case diveLocal(zoneLabel: String)
    }

    /// - keepsImportedWallClock: 시간대를 모르는 가져온 다이브가 파일의 벽시계 기준(wallClockZone)을 갖고 있다.
    ///   시간대를 아는 기록에서는 무시한다.
    nonisolated static func kind(stamp: DiveTimeZoneStamp, date: Date, device: TimeZone = .current,
                                 locale: Locale = .current, keepsImportedWallClock: Bool = false) -> Kind? {
        guard let zone = stamp.timeZone else { return keepsImportedWallClock ? .unknownKeptAsImported : .unknown }
        guard DiveLocalTime.differsFromDevice(date, zone: zone, device: device) else { return nil }
        let label = DiveLocalTime.zoneLabel(date, in: zone, locale: locale)
        return stamp.source == .inferredAtMigration ? .estimated(zoneLabel: label) : .diveLocal(zoneLabel: label)
    }

    static func text(stamp: DiveTimeZoneStamp, date: Date, device: TimeZone = .current,
                     keepsImportedWallClock: Bool = false) -> String? {
        switch kind(stamp: stamp, date: date, device: device, keepsImportedWallClock: keepsImportedWallClock) {
        case .none: return nil
        case .unknown: return "log.time_zone.unknown".localized
        case .unknownKeptAsImported: return "log.time_zone.unknown_as_imported".localized
        case .estimated(let label): return String(format: "log.time_zone.estimated_fmt".localized, label)
        case .diveLocal(let label): return String(format: "log.time_zone.dive_local_fmt".localized, label)
        }
    }
}

/// 2.2 (lane timezone, 오너 결정 §8 마지막 항): 2.2 이전 로그의 시간대를 **한 번** 고정한다.
///
/// 옛 로그에는 시간대가 없어, 그대로 두면 표시가 '지금 이 기기의 시간대'를 따라간다 — 사용자가 해외로 나가는 순간 지금
/// 보고 있는 과거 다이브의 시각이 바뀐다. 이 기기가 처음 읽을 때의 시간대를 추정(inferredAtMigration)으로 적어 지금 보이는
/// 시각을 보존한다. 절대 시각(date)과 modifiedDate는 건드리지 않는다 — 수정 시각을 올리면 추정 하나 때문에 이 기기 사본이
/// iCloud 병합에서 다른 기기의 편집을 이기고 전체 필드를 다시 올린다(2.2 cloudon 뒤에도 그대로 — 추정은 다음 편집·수동 백업 때
/// 함께 올라간다). 이미 아는 기록(워치 기록·가져온 오프셋·앞선 추정)은 그대로다(멱등).
/// 적용 지점: 로그 파일 로드(그 자리에서 로컬 파일에 다시 쓴다), iCloud 병합 결과, 워치 수신(구 워치 빌드의 로그).
/// iCloud 결과는 먼저 reconcileSyncState가 이 기기의 기록을 되돌려 싣고(carryingLocalStamps), 그래도 모르는 로그만 여기서 고정한다.
enum DiveTimeZoneMigration {
    /// 시간대를 모르는 로그만 추정으로 고정한다. `changed` = 새로 적힌 로그 수(0이면 아무것도 바뀌지 않았다).
    nonisolated static func stampingLegacy(_ logs: [DiveLog], zone: TimeZone = .current) -> (logs: [DiveLog], changed: Int) {
        var changed = 0
        let out = logs.map { log -> DiveLog in
            guard !log.timeZoneStamp.isKnown else { return log }
            var l = log
            l.timeZoneStamp = DiveTimeZoneStamp.stampingLegacy(log.timeZoneStamp, diveStart: log.date, zone: zone)
            changed += 1
            return l
        }
        return (out, changed)
    }

    /// 한 건 — 워치 수신 경로용.
    nonisolated static func stampingLegacy(_ log: DiveLog, zone: TimeZone = .current) -> DiveLog {
        stampingLegacy([log], zone: zone).logs[0]
    }

    /// 2.2 (lane timezone 리뷰 #1): iCloud 결과(`incoming`)에 이 기기 로그(`local`)의 시간대 기록을 id별로 되돌려 싣는다.
    ///   시간대 필드는 게이트가 열리기 전(2.2 cloudon 전) CloudKit에 오르지 않았고, 그 뒤에도 다시 올라가지 않은 로그·구버전이 올린
    ///   로그의 클라우드 사본에는 없다(DiveTimeZoneCloudSync).
    ///   fullSync의 mergeLogs는 이 기기 기록을 지켰지만, '교체'(.replace) 복원은 클라우드 사본을 그대로 돌려줬다.
    ///   reconcileSyncState는 await 동안 바뀌지 않은 로그를 그 사본으로 남겼고, 적용 단계가 '모름'을 지금 이 기기 시간대의
    ///   추정으로 찍었다 — 서울에서 교체 복원하면 발리 10:00 다이브가 11:00이 됐다. 규칙은 병합과 같다(DiveTimeZoneStamp.preferred:
    ///   더 믿을 만한 쪽, 같은 순위면 이 기기 값). 이 기기에 없는 로그(새 기기 복원)는 그대로 두고, 적용 단계의 1회 고정이 맡는다.
    nonisolated static func carryingLocalStamps(into incoming: [DiveLog], from local: [DiveLog]) -> [DiveLog] {
        let localStamps = Dictionary(local.map { ($0.id, $0.timeZoneStamp) }, uniquingKeysWith: { _, last in last })
        return incoming.map { log in
            guard let kept = localStamps[log.id] else { return log }
            var l = log
            l.timeZoneStamp = .preferred(existing: kept, incoming: log.timeZoneStamp)
            return l
        }
    }
}

/// 2.2 (lane timezone): AI 리포트는 시간대를 갖지 않는다 — 리포트가 가리키는 **로그**의 시간대로 적는다.
///   매칭은 `iPhoneDiveViewModel.report(for:)`와 같은 창(시작 ±300 s · 최대 수심 ±1.5 m · 시간 ±30 s, 가장 가까운 것)이라
///   리포트 화면과 그 로그의 상세 화면이 같은 현지 시각을 보인다. 짝이 없으면 이 기기 시간대.
enum DiveReportTimeZone {
    nonisolated static func matchingLog(for report: DiveReport, in logs: [DiveLog]) -> DiveLog? {
        logs.filter { log in
            abs(report.diveDate.timeIntervalSince(log.date)) < 300
                && abs(report.maxDepth - log.maxDepth) < 1.5
                && abs(report.duration - log.duration) < 30
        }
        .min { abs($0.date.timeIntervalSince(report.diveDate)) < abs($1.date.timeIntervalSince(report.diveDate)) }
    }

    nonisolated static func zone(for report: DiveReport, in logs: [DiveLog], fallback: TimeZone = .current) -> TimeZone {
        matchingLog(for: report, in: logs)?.displayTimeZone ?? fallback
    }
}

extension iPhoneDiveViewModel {
    /// 리포트의 다이브 시각을 적을 시간대 — 짝 로그의 현지, 없으면 이 기기.
    func displayTimeZone(for report: DiveReport) -> TimeZone {
        DiveReportTimeZone.zone(for: report, in: logs)
    }
}

#endif
