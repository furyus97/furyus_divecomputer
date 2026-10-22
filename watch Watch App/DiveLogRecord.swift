import Foundation
import SwiftData

#if os(watchOS)

// MARK: - SwiftData Dive Log Record

@Model
final class DiveLogRecord {
    var id: UUID
    var date: Date
    var startTime: Date
    var endTime: Date
    var duration: TimeInterval

    var diveMode: String  // "scuba"
    var maxDepth: Double
    var avgDepth: Double
    var temperature: Double
    var maxAscentRate: Double
    var ndlMin: Int

    // GPS
    var entryLatitude: Double?
    var entryLongitude: Double?
    var exitLatitude: Double?
    var exitLongitude: Double?
    var locationName: String?

    // Samples (stored as JSON Data for efficiency)
    // v1.2 (2026-06 실사용 잔여): 보존 정리(DiveLogStore.performRetentionCleanup)가
    //   "iPhone 전송 확정 + 6개월 경과 + route 보유" 레코드에 한해 depthSamplesData를 nil 처리할 수 있다
    //   (1Hz 수심은 iPhone에 전송된 routeSamples의 depth로 복원 가능 — route 없는 레코드는 유일본이라 보존).
    var depthSamplesData: Data?
    // ⚠️ heartRateSamplesData는 iPhone/클라우드에 사본이 없는 유일본(DiveLog 페이로드에 HR 필드 없음) —
    //   보존 정리에서 절대 삭제 금지.
    var heartRateSamplesData: Data?

    // Estimated Dive Route — JSON 인코딩 (옵셔널, lightweight migration 안전)
    var routeSamplesData: Data?
    var routeMetricsData: Data?

    // v1.2: 프리다이브 서브잠수 배열 — JSON 인코딩 (옵셔널, lightweight migration 안전)
    var freediveSubDivesData: Data?

    // v2.0 (오너 결정): 다이빙 중 액션 버튼으로 찍은 지점(시각·수심) — 같은 JSON 패턴.
    //   종전에는 이 버튼이 메모리 디버그 로그에만 한 줄을 남겨 아무 데도 저장되지 않았다.
    var markersData: Data?

    // v2.0: 프리다이브 세션 메타 — 종목 태그(CWT/CWTB/FIM/STA/DYN/DNF) + 총 수면휴식(s).
    //   옵셔널 → 자동 lightweight migration 안전(기존 레코드 nil 로드). 스쿠버는 항상 nil.
    var freediveDiscipline: String?
    var freediveSurfaceRestTime: Double?

    // Dive number
    var diveNumber: Int

    /// v4.0.8 (audit fix S3): 안전정지 완료 여부.
    ///   true = 정상 완료 (180s @ 3-6m)
    ///   false = 권고 대상이었으나 미완료 (조기 surfacing, force-end 등)
    ///   nil = 안전정지 권고 자체가 없었던 다이빙 (얕은/짧은 다이빙)
    /// 옵셔널이라 SwiftData 자동 lightweight migration — 기존 레코드는 nil 로드.
    var safetyStopCompleted: Bool?

    // v1.1.4 (2026-07, 안전/데이터손실 수정): 이전엔 이 리치 필드들을 SwiftData에 저장하지 않아,
    //   종료 직후 직접 전송이 실패하고 폴백 재전송(DiveLogStore.makeDiveLog)만 도착하는 오프라인/재부팅/
    //   신규기기 케이스에서 tankConfig가 Air 21%로, noFly/GF/deco가 nil로 '영구 손실'됐다(Nitrox가 Air로
    //   기록되는 위험 포함). 이제 레코드에 영속해 무손실 재전송이 가능하다. 전부 옵셔널 → 자동 마이그레이션 안전.
    var tankConfigData: Data?     // JSON 인코딩한 TankConfig (가스종류 + O₂% + 용량 + 시작압)
    var noFlyUntil: Date?
    var gfLow: Int?
    var gfHigh: Int?
    var decoRequired: Bool?
    var avgSAC: Double?
    var startBar: Double?
    var endBar: Double?
    /// v2.2 (lane B): 산소 노출 — 종료 CNS(%, 잔류 포함)와 이번 다이브 OTU. 옵셔널 → 자동 lightweight migration
    ///   (기존 레코드 nil = 미기록). 폴백 재전송(DiveLogStore.makeDiveLog)도 이 값을 싣는다. CloudKit 필드가 아니다.
    var cnsPercent: Double?
    var otu: Double?
    /// 2.2 (lane timezone, 오너 결정 §8): 다이브(세션) 시작 시의 시간대 — 표시 전용(date/startTime은 절대 시각 그대로).
    ///   옵셔널 → 자동 lightweight migration(기존 레코드 nil). 출처는 DiveTimeZoneSource 원시 문자열로 둔다 —
    ///   SwiftData 열에 열거형을 직접 두면 미래 원시값에서 로드가 깨질 수 있다. 2.2 이전 레코드는 configure 때 한 번
    ///   이 기기의 현재 시간대로 고정하고 inferredAtMigration으로 적는다(DiveLogStore.stampLegacyRecordTimeZones).
    var timeZoneIdentifier: String?
    var utcOffsetSeconds: Int?
    var timeZoneSource: String?
    /// v2.2 (cns 레인, 오너 결정 2026-09-27 §3): ppO₂가 CNS 모델 범위(1.6 bar)를 넘은 적이 있는가 — 그 구간 CNS는 1.6 bar 줄의
    ///   속도로만 셌으므로 로그의 CNS는 하한이다. 옵셔널 → 자동 lightweight migration(기존 레코드 nil = 미기록). CloudKit 필드가 아니다.
    var o2ModelRangeExceeded: Bool?

    init(
        id: UUID = UUID(),
        date: Date,
        startTime: Date,
        endTime: Date,
        duration: TimeInterval,
        diveMode: String,
        maxDepth: Double,
        avgDepth: Double,
        temperature: Double,
        maxAscentRate: Double,
        ndlMin: Int,
        entryLatitude: Double? = nil,
        entryLongitude: Double? = nil,
        exitLatitude: Double? = nil,
        exitLongitude: Double? = nil,
        locationName: String? = nil,
        depthSamples: [DepthSampleRecord] = [],
        heartRateSamples: [HeartSampleRecord] = [],
        diveNumber: Int = 0,
        safetyStopCompleted: Bool? = nil,
        freediveSubDives: [FreediveSubDive]? = nil,
        markers: [DiveMarker]? = nil,   // v2.0: 액션 버튼 지점 표시
        freediveDiscipline: String? = nil,          // v2.0
        freediveSurfaceRestTime: Double? = nil,     // v2.0
        tankConfig: TankConfig? = nil,
        noFlyUntil: Date? = nil,
        gfLow: Int? = nil,
        gfHigh: Int? = nil,
        decoRequired: Bool? = nil,
        avgSAC: Double? = nil,
        startBar: Double? = nil,
        endBar: Double? = nil,
        cnsPercent: Double? = nil,   // v2.2 (lane B)
        otu: Double? = nil,
        timeZone: DiveTimeZoneStamp = .unknown,   // 2.2 (lane timezone)
        o2ModelRangeExceeded: Bool? = nil   // v2.2 (cns 레인)
    ) {
        // id 기본인자 — PendingDiveLog.id를 그대로 넘겨 영속 스토어 dedup이 가능하게 한다(H7).
        self.id = id
        self.date = date
        self.startTime = startTime
        self.endTime = endTime
        self.duration = duration
        self.diveMode = diveMode
        self.maxDepth = maxDepth
        self.avgDepth = avgDepth
        self.temperature = temperature
        self.maxAscentRate = maxAscentRate
        self.ndlMin = ndlMin
        self.entryLatitude = entryLatitude
        self.entryLongitude = entryLongitude
        self.exitLatitude = exitLatitude
        self.exitLongitude = exitLongitude
        self.locationName = locationName
        self.depthSamplesData = try? JSONEncoder().encode(depthSamples)
        self.heartRateSamplesData = try? JSONEncoder().encode(heartRateSamples)
        self.diveNumber = diveNumber
        self.safetyStopCompleted = safetyStopCompleted
        if let subs = freediveSubDives, !subs.isEmpty {
            self.freediveSubDivesData = try? JSONEncoder().encode(subs)
        }
        if let marks = markers, !marks.isEmpty {
            self.markersData = try? JSONEncoder().encode(marks)
        }
        // v2.0: 프리다이브 세션 메타
        self.freediveDiscipline = freediveDiscipline
        self.freediveSurfaceRestTime = freediveSurfaceRestTime
        // v1.1.4: 리치 필드 영속 (무손실 재전송)
        self.tankConfigData = tankConfig.flatMap { try? JSONEncoder().encode($0) }
        self.noFlyUntil = noFlyUntil
        self.gfLow = gfLow
        self.gfHigh = gfHigh
        self.decoRequired = decoRequired
        self.avgSAC = avgSAC
        self.startBar = startBar
        self.endBar = endBar
        self.cnsPercent = cnsPercent
        self.otu = otu
        self.timeZoneIdentifier = timeZone.identifier
        self.utcOffsetSeconds = timeZone.utcOffsetSeconds
        self.timeZoneSource = timeZone.source?.rawValue
        self.o2ModelRangeExceeded = o2ModelRangeExceeded
    }

    /// 영속된 TankConfig 복원 (없으면 nil → 호출부가 기본 처리).
    var tankConfig: TankConfig? {
        tankConfigData.flatMap { try? JSONDecoder().decode(TankConfig.self, from: $0) }
    }

    // MARK: - Computed Sample Accessors

    var depthSamples: [DepthSampleRecord] {
        guard let data = depthSamplesData else { return [] }
        return (try? JSONDecoder().decode([DepthSampleRecord].self, from: data)) ?? []
    }

    var heartRateSamples: [HeartSampleRecord] {
        guard let data = heartRateSamplesData else { return [] }
        return (try? JSONDecoder().decode([HeartSampleRecord].self, from: data)) ?? []
    }

    var routeSamples: [DiveRouteSample] {
        guard let data = routeSamplesData else { return [] }
        return (try? JSONDecoder().decode([DiveRouteSample].self, from: data)) ?? []
    }

    var routeMetrics: DiveRouteMetrics? {
        guard let data = routeMetricsData else { return nil }
        return try? JSONDecoder().decode(DiveRouteMetrics.self, from: data)
    }

    var freediveSubDives: [FreediveSubDive]? {
        guard let data = freediveSubDivesData else { return nil }
        return try? JSONDecoder().decode([FreediveSubDive].self, from: data)
    }

    var markers: [DiveMarker]? {
        guard let data = markersData else { return nil }
        return try? JSONDecoder().decode([DiveMarker].self, from: data)
    }

    func setRoute(samples: [DiveRouteSample], metrics: DiveRouteMetrics) {
        // v4.0.9: CloudKit field size 1MB 한계 가드 — 초과 시 progressive downsample.
        // v1.2 (2026-06 실사용 잔여): 실측 JSON ~143 bytes/sample(Int 1 + Double 5 필드 텍스트 직렬화)
        //   — 3600 samples(1h) ≈ 515KB. 이전 "~24 bytes ≈ 86KB" 주석은 과소 추정이라 교정.
        //   1MB 가드는 유효하나 2시간급 다이브는 실제로 다운샘플 경로에 도달할 수 있음.
        var currentSamples = samples
        var encoded = (try? JSONEncoder().encode(currentSamples)) ?? Data()
        let limit = 900_000  // 안전 마진 (1MB 한계 직전)
        while encoded.count > limit && currentSamples.count > 100 {
            // 1/2씩 다운샘플 (홀수 인덱스 제거)
            currentSamples = stride(from: 0, to: currentSamples.count, by: 2).map { currentSamples[$0] }
            encoded = (try? JSONEncoder().encode(currentSamples)) ?? Data()
        }
        self.routeSamplesData = encoded.isEmpty ? nil : encoded
        self.routeMetricsData = try? JSONEncoder().encode(metrics)
    }

    /// Duration formatted as "MM:SS"
    var durationFormatted: String {
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return "\(minutes):\(String(format: "%02d", seconds))"
    }

    /// Duration formatted as "XX분" / "XXmin" — 사용자 로케일 단위.
    /// v2.0 (2026-09, 전체 감사): "min"이 하드코딩돼 한국어·일본어·중국어·러시아어·터키어에서
    ///   번역되지 않았다. CLAUDE.md 규약대로 분 단위는 unit.minute("min", SI)를 쓴다 — 절대 "m"이 아니다.
    /// 이 로그에서 **수심이 그 종목의 값인가**. STA/DYN/DNF는 아니다 — 태그 없는 구 로그는 데이터로 폴백.
    ///
    /// v2.0.1 (감사 3라운드): 상세 화면과 로그북 목록이 각자 판정하다가 목록 사본에만 미러가 빠져,
    ///   STA/DYN 세션이 목록에서 '0.0m'로 찍혔다 — **없는 값을 실측처럼** 보여주고, 한 로그의
    ///   대표값이 화면마다 달라졌다. 판정을 모델 한 곳으로 올려 두 화면이 갈라질 수 없게 한다.
    var freediveUsesDepth: Bool {
        guard (DiveMode(rawValue: diveMode) ?? .scuba) == .freedive else { return true }
        let tag = freediveDiscipline ?? ""
        if tag == "STA" || tag == "DYN" || tag == "DNF" { return false }
        if ["CWT", "CWTB", "FIM"].contains(tag) { return true }
        return maxDepth > 0.05
    }

    /// 수심을 쓰지 않는 종목의 **대표값** — 수심 칸을 대신한다.
    /// DYN/DNF는 최장 거리(기록 당시 풀 단위로 되돌려), STA는 최장 호흡정지. 없으면 nil.
    var freediveHeadlineText: String? {
        guard !freediveUsesDepth else { return nil }
        let subs = freediveSubDives ?? []
        let tag = freediveDiscipline ?? ""
        if tag == "DYN" || tag == "DNF" {
            guard let best = subs.compactMap({ $0.distance }).filter({ $0 > 0.5 }).max() else { return nil }
            let yards = subs.first(where: { ($0.distance ?? 0) == best })?.poolIsYards ?? false
            let value = yards ? best / 0.9144 : best
            return "\(UnitConversion.decimal(value, fractionDigits: 0)) \(yards ? "yd" : "m")"
        }
        guard let longest = subs.map(\.duration).max(), longest > 0 else { return nil }
        return FreediveFormat.clock(longest)
    }

    /// v2.1 (2026-09-22, 전체 점검): 분을 **내림**해 1분 미만을 '0min'으로 찍었다. 프리다이브의 duration은
    ///   호흡정지 합계(DiveMainView: summary.totalDiveTime)라 한 번의 STA 55초가 '0min', 1:59가 '1min'으로 보였다 —
    ///   같은 행의 대표값은 '0:55'인데. 규칙은 DiveLogRecordText.rowDurationText 한 곳.
    var durationMinutes: String {
        DiveLogRecordText.rowDurationText(duration: duration,
                                          isFreedive: (DiveMode(rawValue: diveMode) ?? .scuba) == .freedive)
    }

    /// Relative date string
    /// v1.1.4 (2026-06 언어 정밀): "Today"/"Yesterday" 영어 리터럴 → 로케일 키(한국어 UI에도 영어로 보이던 문제),
    ///   날짜 패턴은 고정 "MMM d"(월-일 순서)가 프랑스/독일 등에서 어순이 틀려 → setLocalizedDateFormatFromTemplate로
    ///   로케일별 월/일 순서·월 이름 적용.
    /// v2.1 (2026-09-22, 전체 점검): 연도를 절대 적지 않아 2025-09-22와 2026-09-22 다이브가 목록·상세에서
    ///   똑같이 'Sep 22'였다(워치 로그는 지워지지 않으므로 여러 해가 쌓인다). 올해가 아니면 연도를 붙인다.
    var relativeDateString: String {
        // 2.2 (lane timezone): 다이브 현지 날짜 — 귀국 후에도 '9월 5일' 다이브가 '9월 6일'이 되지 않는다.
        DiveLogRecordText.relativeDate(date, diveZone: displayTimeZone)
    }

    /// v2.1 (2026-09-22, 전체 점검): 최대 상승·최저 NDL은 **1Hz 샘플에서 계산한 값**인데(saveDiveLogLocally),
    ///   크래시 복구 finalize는 새 프로세스의 빈 버퍼로 저장해 '상승 0.0 · NDL 99'가 실측처럼 남는다.
    ///   그런 로그는 이 값들을 모른다. 보존 정리는 depthSamplesData를 nil로 비우지만 요약은 저장 당시 실측이다.
    var sampleDerivedSummaryIsKnown: Bool {
        DiveLogRecordText.sampleDerivedSummaryIsKnown(depthSamplesData: depthSamplesData,
                                                       sampleCount: depthSamples.count)
    }

    /// v2.1 (2026-09-22, 전체 점검): 보존 정리(설정 → 동기화된 상세 데이터 정리)가 1Hz 수심을 비운 로그.
    ///   정리 대상은 경로(수심 포함)가 iPhone에 도달한 것이 확인된 로그뿐이다(DiveLogStore.retentionCleanupCandidates).
    var depthProfileMovedToiPhone: Bool {
        depthSamplesData == nil
    }

    /// 시각 문자열 — 로케일의 12/24시간제를 따른다.
    /// v2.0 (감사): "HH:mm" 고정이라 12시간제를 쓰는 지역에서 오후 5시가 17:00으로 나왔다.
    /// 2.2 (lane timezone): 다이브 현지 시각(DiveLocalTime) — 이 워치의 지금 시간대로 다시 읽지 않는다.
    var timeString: String {
        DiveLocalTime.dateTime(startTime, date: .omitted, time: .shortened, in: displayTimeZone)
    }

    var hasLocation: Bool {
        entryLatitude != nil && entryLongitude != nil
    }
}

// MARK: - Log text rules (v2.1 (2026-09-22, 전체 점검))

/// 워치 로그북·로그 상세가 같이 쓰는 표기 규칙. 순수 함수라 테스트가 표로 고정한다.
enum DiveLogRecordText {
    /// 목록 행의 시간. 프리다이브는 항상 m:ss(호흡정지 합계는 초 단위가 내용이다), 스쿠버는 분(1분 미만은 m:ss).
    static func rowDurationText(duration: TimeInterval, isFreedive: Bool) -> String {
        let total = max(0, Int(duration))
        if isFreedive || total < 60 {
            return "\(total / 60):\(String(format: "%02d", total % 60))"
        }
        return "\(total / 60)\("unit.minute".localized)"
    }

    /// 오늘/어제는 키, 그 외는 로케일 날짜 — 올해가 아니면 연도 포함.
    /// 2.2 (lane timezone): 다이브의 날짜는 **다이브 현지 달력**의 연·월·일(`diveZone`, 없으면 `calendar`의 시간대 — 종전과 같다).
    ///   '오늘/어제'는 그 연·월·일을 이 워치의 오늘·어제(`calendar`)와 비교한다 — 현지 날짜가 곧 다이버가 기억하는 날짜다.
    static func relativeDate(_ date: Date, now: Date = Date(),
                             calendar: Calendar = .current, locale: Locale = .current,
                             diveZone: TimeZone? = nil) -> String {
        var diveCalendar = calendar
        diveCalendar.timeZone = diveZone ?? calendar.timeZone
        let day: Set<Calendar.Component> = [.year, .month, .day]
        let d = diveCalendar.dateComponents(day, from: date)
        func same(_ other: Date) -> Bool {
            let o = calendar.dateComponents(day, from: other)
            return d.year == o.year && d.month == o.month && d.day == o.day
        }
        if same(now) {
            return "logbook.today".localized
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), same(yesterday) {
            return "logbook.yesterday".localized
        }
        let sameYear = d.year == calendar.component(.year, from: now)
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = diveCalendar
        formatter.timeZone = diveCalendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate(sameYear ? "MMMd" : "yMMMd")
        return formatter.string(from: date)
    }

    /// 샘플에서 계산한 요약(최대 상승·최저 NDL)을 아는가. 샘플 배열이 **비어 있는 채로 저장된** 로그만 모른다.
    ///   depthSamplesData == nil은 보존 정리(요약은 실측)라 안다.
    static func sampleDerivedSummaryIsKnown(depthSamplesData: Data?, sampleCount: Int) -> Bool {
        !(depthSamplesData != nil && sampleCount == 0)
    }

    /// 최저 NDL. 99는 DecoEngine의 '무제한' 센티넬(ndlMinutes: 99 = unlimited) — 라이브 화면처럼 ∞로 적는다.
    ///   모르는 값은 '—'. 단위는 리터럴 " min" 그대로 둔다 — NDL/TTS의 `min`은 오너 결정(v2.0.1 감사 3라운드 #5,
    ///   InstrumentUnitConventionTests)으로 전부 리터럴이며, 로그 상세만 unit.minute로 바꾸면 같은 다이브가
    ///   '로그 NDL 12분' vs '다이브 중 NDL 12 min'으로 갈라진다.
    static func ndlText(ndlMin: Int, known: Bool) -> String {
        guard known else { return "—" }
        if ndlMin >= 99 { return "∞" }
        return "\(ndlMin) min"
    }

    /// 최대 상승 속도. 피트는 정수, 미터는 소수 1자리(워치 전 화면의 수심 규칙과 같다). 모르는 값은 '—'.
    static func ascentText(metersPerMinute mpm: Double, unit: DepthUnit, known: Bool) -> String {
        guard known else { return "—" }
        let isFeet = unit == .feet
        let v = isFeet ? mpm * UnitConversion.metersPerMinToFeetPerMin : mpm
        return "\(UnitConversion.decimal(v, fractionDigits: isFeet ? 0 : 1)) \(unit.symbol)/min"
    }
}

// MARK: - Sample Records

struct DepthSampleRecord: Codable {
    let timestamp: TimeInterval  // seconds from dive start
    let depth: Double            // meters
}

struct HeartSampleRecord: Codable {
    let timestamp: TimeInterval
    let bpm: Int
}

#endif
