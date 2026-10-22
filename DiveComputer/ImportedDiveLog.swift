//
//  ImportedDiveLog.swift
//  DiveComputer (iPhone)
//
//  v2.2 (lane A): 다른 다이브 컴퓨터·로그북(Subsurface 등)에서 UDDF로 가져온 다이브.
//
//  **왜 DiveLog가 아니라 별도 타입인가.** 가져온 다이브는 이 앱이 측정한 기록이 아니다. 비행금지(NoFlyEngine),
//  조직 부하·NDL 이력, PersonalBaseline 학습, AI 리포트 생성, CloudKit 동기화, 워치 전송은 전부 `DiveLog`와
//  `iPhoneDiveViewModel.logs`를 입력으로 받는다. 가져온 다이브를 같은 타입으로 섞으면 그 여섯 경로 각각에
//  '가져온 것은 빼라'는 조건을 달아야 하고, 하나만 빠져도 남의 컴퓨터가 잰 값이 이 앱의 안전 계산에 들어간다.
//  타입을 나누면 그 경로들은 이 값을 **받을 수조차 없다** — 컴파일러가 격리를 강제한다.
//  (ImportedDiveIsolationTests가 이 타입을 언급할 수 있는 파일 목록을 고정한다.)
//
//  저장: Application Support/importedDiveLogs.v1.json. 계정 삭제는 이 파일도 지운다(AuthManager.deleteAccount).
//  v2.2 (io, 오너 결정 2026-09-27 §7): CloudKit에도 동기화한다 — 단 `DiveLog` 레코드가 아니라 **자기 레코드 타입**
//  (`ImportedDive`)으로, 출처 메타데이터(source = imported, 원본 형식, 소프트웨어·기기)와 함께. Production 스키마가
//  잠겨 있어 필드를 배포하기 전에는 `ImportedDiveCloudSync.fieldsDeployed == false`로 아무것도 쓰지 않았다
//  (ImportedDiveCloudSync.swift — 2.2 cloudon, 2026-09-28 배포로 열림). 로그북 통계에는 들어가지만(`logbookStatSample`), 비행금지·조직 부하·NDL·감압·
//  CNS 이월에는 여전히 쓰이지 않는다(trusted import 개념 전까지 — LogbookStatisticsIsolationTests).
//

#if os(iOS)
import Foundation

/// 가져온 다이브의 1개 프로파일 샘플. 키를 짧게 둔다 — 다이브당 수천 개라 파일 크기에 그대로 곱해진다.
nonisolated struct ImportedDiveSample: Codable, Equatable {
    /// 다이브 시작 후 경과 시간(초). UDDF의 divetime — 간격이 고르지 않을 수 있어 **이 값으로** 배치한다.
    var t: Double
    /// 수심(m).
    var depth: Double
    /// 수온(°C) — 그 샘플에 있을 때만.
    var temperature: Double?
    /// 탱크 압력(bar) — 그 샘플에 있을 때만.
    var pressure: Double?

    init(t: Double, depth: Double, temperature: Double? = nil, pressure: Double? = nil) {
        self.t = t
        self.depth = depth
        self.temperature = temperature
        self.pressure = pressure
    }

    private enum CodingKeys: String, CodingKey {
        case t, depth = "d", temperature = "c", pressure = "p"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        t = try c.decodeIfPresent(Double.self, forKey: .t) ?? 0
        depth = try c.decodeIfPresent(Double.self, forKey: .depth) ?? 0
        temperature = try c.decodeIfPresent(Double.self, forKey: .temperature)
        pressure = try c.decodeIfPresent(Double.self, forKey: .pressure)
    }
}

/// 다른 컴퓨터·로그북에서 가져온 다이브 1회 — 읽기 전용 기록.
nonisolated struct ImportedDiveLog: Identifiable, Codable, Equatable {
    var id: UUID
    /// 가져온 시각.
    var importedAt: Date
    /// UDDF generator 이름(예: "Subsurface Divelog"). 없으면 빈 문자열.
    var sourceName: String
    /// 가져온 파일 이름.
    var sourceFileName: String
    /// 원본 파일 안의 dive id 속성(있으면).
    var sourceDiveID: String?
    /// 원본 컴퓨터(divecomputer name/model), 있으면.
    var sourceComputer: String?
    /// v2.2 (io): 원본 파일 형식 — 지금은 UDDF 하나(`ImportedDiveSourceFormat.uddf`). CloudKit `sourceFormat`.
    var sourceFormat: String
    /// v2.2 (io): 원본을 만든 소프트웨어의 버전(UDDF generator/version), 있으면. CloudKit `sourceSoftwareVersion`.
    var sourceSoftwareVersion: String?

    var date: Date
    /// 초.
    var duration: TimeInterval
    /// m.
    var maxDepth: Double
    /// m — 원본에 있거나 샘플로 계산할 수 있을 때만.
    var avgDepth: Double?
    /// °C
    var waterTempMin: Double?
    var waterTempMax: Double?
    var waterTempAvg: Double?
    /// 호흡 기체 산소·헬륨 비율(%) — 원본에 있을 때만.
    var oxygenPercent: Double?
    var heliumPercent: Double?
    /// L
    var tankVolumeLiters: Double?
    /// bar
    var startBar: Double?
    var endBar: Double?
    var siteName: String?
    var latitude: Double?
    var longitude: Double?
    var notes: String
    var buddy: String
    var diveNumber: Int?
    var samples: [ImportedDiveSample]
    /// 2.2 (lane timezone, 오너 결정 §8): 원본 datetime의 UTC 오프셋(초) — **원본에 오프셋이 있었을 때만**.
    ///   없으면 nil이고 추측하지 않는다(시간대는 '모름' — 표시는 아래 벽시계 기준으로 파일의 시각 그대로). 식별자는 UDDF에 없다.
    var utcOffsetSeconds: Int?
    /// 2.2 (lane timezone 리뷰 #2): 원본에 오프셋이 **없을 때**, 파일에 적힌 벽시계를 어느 기기에서든 그대로 다시 그리기 위한
    ///   기준(초) = 같은 datetime 글자를 UTC로 읽은 순간 − 저장한 절대 시각. **다이브의 시간대라는 주장이 아니다** —
    ///   timeZoneStamp는 계속 '모름'이고 상세 화면도 '시간대 정보 없음'이라고 말한다. 이 값이 없으면 표시가 '지금 이 기기의
    ///   시간대'로 다시 해석됐다(서울에서 가져온 10:30이 발리에서 09:30 — §8 위반). 원본 오프셋이 있는 다이브에는 nil.
    ///   2.2 TestFlight(154)에서 이미 가져온 다이브는 처음 읽을 때 한 번 고정한다(ImportedDiveWallClock).
    var wallClockOffsetSeconds: Int?

    init(id: UUID = UUID(),
         importedAt: Date = Date(),
         sourceName: String = "",
         sourceFileName: String = "",
         sourceDiveID: String? = nil,
         sourceComputer: String? = nil,
         sourceFormat: String = ImportedDiveSourceFormat.uddf,
         sourceSoftwareVersion: String? = nil,
         date: Date,
         duration: TimeInterval,
         maxDepth: Double,
         avgDepth: Double? = nil,
         waterTempMin: Double? = nil,
         waterTempMax: Double? = nil,
         waterTempAvg: Double? = nil,
         oxygenPercent: Double? = nil,
         heliumPercent: Double? = nil,
         tankVolumeLiters: Double? = nil,
         startBar: Double? = nil,
         endBar: Double? = nil,
         siteName: String? = nil,
         latitude: Double? = nil,
         longitude: Double? = nil,
         notes: String = "",
         buddy: String = "",
         diveNumber: Int? = nil,
         samples: [ImportedDiveSample] = [],
         utcOffsetSeconds: Int? = nil,
         wallClockOffsetSeconds: Int? = nil) {
        self.id = id
        self.importedAt = importedAt
        self.sourceName = sourceName
        self.sourceFileName = sourceFileName
        self.sourceDiveID = sourceDiveID
        self.sourceComputer = sourceComputer
        self.sourceFormat = sourceFormat
        self.sourceSoftwareVersion = sourceSoftwareVersion
        self.date = date
        self.duration = duration
        self.maxDepth = maxDepth
        self.avgDepth = avgDepth
        self.waterTempMin = waterTempMin
        self.waterTempMax = waterTempMax
        self.waterTempAvg = waterTempAvg
        self.oxygenPercent = oxygenPercent
        self.heliumPercent = heliumPercent
        self.tankVolumeLiters = tankVolumeLiters
        self.startBar = startBar
        self.endBar = endBar
        self.siteName = siteName
        self.latitude = latitude
        self.longitude = longitude
        self.notes = notes
        self.buddy = buddy
        self.diveNumber = diveNumber
        self.samples = samples
        self.utcOffsetSeconds = utcOffsetSeconds
        self.wallClockOffsetSeconds = wallClockOffsetSeconds
    }

    private enum CodingKeys: String, CodingKey {
        case id, importedAt, sourceName, sourceFileName, sourceDiveID, sourceComputer
        case sourceFormat, sourceSoftwareVersion   // v2.2 (io)
        case date, duration, maxDepth, avgDepth, waterTempMin, waterTempMax, waterTempAvg
        case oxygenPercent, heliumPercent, tankVolumeLiters, startBar, endBar
        case siteName, latitude, longitude, notes, buddy, diveNumber, samples
        case utcOffsetSeconds   // 2.2 (lane timezone)
        case wallClockOffsetSeconds   // 2.2 (lane timezone 리뷰 #2)
    }

    /// CLAUDE.md: 영속 타입의 모든 필드는 decodeIfPresent ?? 기본값 — 기본값만으로는 합성 디코더가 키를 요구한다.
    ///   date 하나만 필수다(시각 없는 다이브는 중복 판정도 정렬도 할 수 없다).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        date = try c.decode(Date.self, forKey: .date)
        importedAt = try c.decodeIfPresent(Date.self, forKey: .importedAt) ?? date
        sourceName = try c.decodeIfPresent(String.self, forKey: .sourceName) ?? ""
        sourceFileName = try c.decodeIfPresent(String.self, forKey: .sourceFileName) ?? ""
        sourceDiveID = try c.decodeIfPresent(String.self, forKey: .sourceDiveID)
        sourceComputer = try c.decodeIfPresent(String.self, forKey: .sourceComputer)
        // v2.2 (io): 이 필드가 생기기 전의 저장본은 전부 UDDFImporter가 만들었다(가져오기 경로가 UDDF 하나뿐이었다) —
        //   그래서 빠진 값의 기본값 'uddf'는 추측이 아니라 사실이다. 새 형식을 추가하면 그 경로는 값을 명시한다.
        sourceFormat = try c.decodeIfPresent(String.self, forKey: .sourceFormat) ?? ImportedDiveSourceFormat.uddf
        sourceSoftwareVersion = try c.decodeIfPresent(String.self, forKey: .sourceSoftwareVersion)
        duration = try c.decodeIfPresent(TimeInterval.self, forKey: .duration) ?? 0
        maxDepth = try c.decodeIfPresent(Double.self, forKey: .maxDepth) ?? 0
        avgDepth = try c.decodeIfPresent(Double.self, forKey: .avgDepth)
        waterTempMin = try c.decodeIfPresent(Double.self, forKey: .waterTempMin)
        waterTempMax = try c.decodeIfPresent(Double.self, forKey: .waterTempMax)
        waterTempAvg = try c.decodeIfPresent(Double.self, forKey: .waterTempAvg)
        oxygenPercent = try c.decodeIfPresent(Double.self, forKey: .oxygenPercent)
        heliumPercent = try c.decodeIfPresent(Double.self, forKey: .heliumPercent)
        tankVolumeLiters = try c.decodeIfPresent(Double.self, forKey: .tankVolumeLiters)
        startBar = try c.decodeIfPresent(Double.self, forKey: .startBar)
        endBar = try c.decodeIfPresent(Double.self, forKey: .endBar)
        siteName = try c.decodeIfPresent(String.self, forKey: .siteName)
        latitude = try c.decodeIfPresent(Double.self, forKey: .latitude)
        longitude = try c.decodeIfPresent(Double.self, forKey: .longitude)
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        buddy = try c.decodeIfPresent(String.self, forKey: .buddy) ?? ""
        diveNumber = try c.decodeIfPresent(Int.self, forKey: .diveNumber)
        samples = try c.decodeIfPresent([ImportedDiveSample].self, forKey: .samples) ?? []
        // 2.2 (lane timezone): 이전에 가져온 다이브엔 키가 없다 → nil(모름). 범위 밖 값도 모름으로.
        utcOffsetSeconds = (try? c.decodeIfPresent(Int.self, forKey: .utcOffsetSeconds))
            .flatMap { $0 }.flatMap { DiveTimeZoneStamp.isValidOffset($0) ? $0 : nil }
        // 2.2 (lane timezone 리뷰 #2): 2.2 TestFlight(154)까지 가져온 다이브엔 키가 없다 → nil. 형식이 틀리거나 범위 밖이어도 nil —
        //   값 하나가 가져온 다이브 파일 전체의 디코드를 깨뜨리지 않게.
        wallClockOffsetSeconds = (try? c.decodeIfPresent(Int.self, forKey: .wallClockOffsetSeconds))
            .flatMap { $0 }.flatMap { DiveTimeZoneStamp.isValidOffset($0) ? $0 : nil }
    }

    /// 기체 이름 — 공기(21%)는 "Air", 헬륨이 있으면 "Tx O2/He", 나머지는 "EANxx". 원본에 기체가 없으면 nil.
    var gasLabel: String? {
        guard let o2 = oxygenPercent else { return nil }
        let he = heliumPercent ?? 0
        if he >= 0.5 { return "Tx \(Int(o2.rounded()))/\(Int(he.rounded()))" }
        if abs(o2 - 21) < 0.5 { return "Air" }
        return "EAN\(Int(o2.rounded()))"
    }

    var hasLocation: Bool { !(siteName ?? "").trimmingCharacters(in: .whitespaces).isEmpty }

    /// 2.2 (lane timezone): 가져온 다이브의 시간대 — 원본에 오프셋이 있었을 때만 안다. 없으면 모름(추측하지 않는다).
    var timeZoneStamp: DiveTimeZoneStamp {
        guard let off = utcOffsetSeconds else { return .unknown }
        return DiveTimeZoneStamp(identifier: nil, utcOffsetSeconds: off, source: .importedFromFile)
    }

    /// 2.2 (lane timezone 리뷰 #2): 시간대를 모를 때 파일의 벽시계를 그대로 그리는 시계. 원본 오프셋이 있으면 nil(그쪽이 우선).
    var wallClockZone: TimeZone? {
        guard utcOffsetSeconds == nil, let off = wallClockOffsetSeconds, DiveTimeZoneStamp.isValidOffset(off) else { return nil }
        return TimeZone(secondsFromGMT: off)
    }

    /// 표시 시간대 — 원본 오프셋 → 파일 벽시계 기준 → `fallback`(이 기기; 둘 다 없는 옛 기록뿐). 상세 화면이 '시간대 모름'을 말한다.
    func displayZone(fallback: TimeZone = .current) -> TimeZone {
        timeZoneStamp.timeZone ?? wallClockZone ?? fallback
    }

    /// 표시 시간대(이 기기를 fallback으로).
    var displayTimeZone: TimeZone { displayZone() }

    /// 내보낼 때 파일의 벽시계를 **오프셋 없이** 써야 하는가 — 시간대는 모르고 벽시계만 안다. 이 기기의 오프셋을 붙이면
    ///   다시 가져올 때 그 추측이 '파일 오프셋'(importedFromFile)으로 둔갑한다.
    var exportsFloatingWallClock: Bool { !timeZoneStamp.isKnown && wallClockZone != nil }

    /// v2.2 (io): 기록의 출처 — 가져온 다이브는 언제나 "imported"(CSV `source` 열, CloudKit `source` 필드와 같은 값).
    static let sourceKind = "imported"

    /// v2.2 (io, 오너 결정 §7): 스쿠버 다이브라는 증거가 원본에 있는가 — 호흡 기체·탱크 부피·탱크 압력 중 하나.
    ///   UDDF에는 다이브 모드가 따로 없고(이 앱의 내보내기는 프리다이빙 잠수에 기체·탱크를 싣지 않는다), 증거가 없으면
    ///   '스쿠버 최대/평균 수심'에 넣지 않는다 — 프리다이빙 잠수를 스쿠버로 세지 않게. 총 다이브·총 시간·수온에는 모드와 무관하게 든다.
    var hasScubaEvidence: Bool {
        oxygenPercent != nil || tankVolumeLiters != nil || startBar != nil || endBar != nil
            || samples.contains { $0.pressure != nil }
    }

    /// v2.2 (io): 로그북 통계 입력 — SAC는 없다(원본에 기록된 SAC가 없고, 새로 계산하지 않는다).
    var logbookStatSample: LogbookStatSample {
        LogbookStatSample(duration: duration,
                          maxDepth: maxDepth,
                          avgDepth: avgDepth,
                          waterTempAvg: waterTempAvg,
                          sac: nil,
                          countsAsScuba: hasScubaEvidence)
    }
}

// MARK: - Legacy wall-clock pin (2.2 TestFlight imports)

/// 2.2 (lane timezone 리뷰 #2, 오너 결정 §8 마지막 항): 2.2 TestFlight(154)에서 이미 가져온 다이브의 표시를 **한 번** 고정한다.
///
/// 그 빌드는 원본 오프셋도 벽시계 기준도 저장하지 않았다. 그래서 표시가 '지금 이 기기의 시간대'를 따라가, 여행을 떠나는 순간
/// 지금 보이는 시각이 바뀐다. 처음 읽을 때 이 기기의 지금 시간대(그 다이브 순간의 오프셋)를 벽시계 기준으로 적어 지금 보이는
/// 시각을 보존한다 — 아이폰 로그의 1회 고정(DiveTimeZoneMigration)과 같은 규칙이다. 시간대는 여전히 '모름'이다
/// (timeZoneStamp는 원본 오프셋만 본다). 절대 시각은 건드리지 않는다. 멱등: 원본 오프셋이나 기준이 이미 있으면 그대로 둔다.
nonisolated enum ImportedDiveWallClock {
    /// 둘 다 없는 다이브만 고정한다. `changed` = 새로 적힌 다이브 수(0이면 쓸 것이 없다).
    static func pinningLegacy(_ dives: [ImportedDiveLog], zone: TimeZone = .current) -> (dives: [ImportedDiveLog], changed: Int) {
        var changed = 0
        let out = dives.map { dive -> ImportedDiveLog in
            guard dive.utcOffsetSeconds == nil, dive.wallClockOffsetSeconds == nil else { return dive }
            var d = dive
            d.wallClockOffsetSeconds = zone.secondsFromGMT(for: dive.date)
            changed += 1
            return d
        }
        return (out, changed)
    }
}

/// v2.2 (io): 가져온 다이브의 원본 파일 형식 어휘 — 저장본·CloudKit·CSV가 같은 문자열을 쓴다.
nonisolated enum ImportedDiveSourceFormat {
    /// 형식 이름은 확장자와 같다 — 리터럴은 UDDFFileType 한 곳에만 둔다(UDDFFileTypeTests).
    static let uddf = UDDFFileType.fileExtension
}

// MARK: - Duplicate detection

/// 가져오기 중복 판정 — 시작 시각 + 다이브 시간.
///
/// 같은 다이브를 두 번 가져오면(같은 파일 재가져오기) 시각·시간이 정확히 같다. 다른 컴퓨터로 같은 다이브를 기록했으면
/// (워치 + 백업 컴퓨터) 시작이 수십 초, 시간이 1–2분 어긋난다 — 두 컴퓨터의 시작·종료 기준이 다르다.
/// 허용 오차는 다이브 길이에 비례시킨다: 45분 스쿠버는 시작 ±3분, 1분짜리 프리다이빙 잠수는 ±30초.
/// 고정 ±3분이면 3분 간격으로 연속되는 프리다이빙 잠수들이 서로의 중복으로 판정돼 버려진다.
nonisolated enum ImportedDiveDuplicateDetector {
    static let minStartToleranceSec: TimeInterval = 30
    static let maxStartToleranceSec: TimeInterval = 180
    static let minDurationToleranceSec: TimeInterval = 60
    static let durationToleranceFraction: Double = 0.15

    /// 두 다이브(시작·시간)가 같은 다이브인가.
    static func isDuplicate(startA: Date, durationA: TimeInterval, startB: Date, durationB: TimeInterval) -> Bool {
        let shorter = max(0, min(durationA, durationB))
        let startTolerance = min(maxStartToleranceSec, max(minStartToleranceSec, shorter * 0.25))
        guard abs(startA.timeIntervalSince(startB)) <= startTolerance else { return false }
        let longer = max(durationA, durationB)
        let durationTolerance = max(minDurationToleranceSec, longer * durationToleranceFraction)
        return abs(durationA - durationB) <= durationTolerance
    }

    struct Partition {
        var fresh: [ImportedDiveLog]
        var duplicates: [ImportedDiveLog]
    }

    /// 후보를 기존 기록(이 앱의 로그 + 이미 가져온 다이브)과, 그리고 **후보끼리** 비교해 나눈다.
    /// - existing: (시작, 시간) 쌍 — DiveLog와 ImportedDiveLog 둘 다 여기로 들어온다(타입을 섞지 않는다).
    static func partition(candidates: [ImportedDiveLog],
                          existing: [(start: Date, duration: TimeInterval)]) -> Partition {
        var known = existing
        var fresh: [ImportedDiveLog] = []
        var duplicates: [ImportedDiveLog] = []
        for candidate in candidates {
            let dup = known.contains { isDuplicate(startA: candidate.date, durationA: candidate.duration,
                                                   startB: $0.start, durationB: $0.duration) }
            if dup {
                duplicates.append(candidate)
            } else {
                fresh.append(candidate)
                known.append((candidate.date, candidate.duration))
            }
        }
        return Partition(fresh: fresh, duplicates: duplicates)
    }
}

// MARK: - Merge (pure)

/// 가져오기·삭제의 순수 규칙 — 뷰모델은 이 결과를 대입하고 저장만 한다(ImportedDiveLogTests가 여기서 규칙을 검사한다).
nonisolated enum ImportedDiveMerge {
    /// 중복 판정에 쓸 기존 기록 — **이 앱의 로그와** 이미 가져온 다이브. 이 앱의 로그를 빼면 워치로 기록한 다이브를
    /// 다른 컴퓨터의 파일에서 다시 가져올 때 같은 다이브가 두 번 들어간다. DiveLog에서는 시작·시간만 읽는다.
    static func existingKeys(logs: [DiveLog], imported: [ImportedDiveLog]) -> [(start: Date, duration: TimeInterval)] {
        logs.map { ($0.date, $0.duration) } + imported.map { ($0.date, $0.duration) }
    }

    struct Outcome {
        /// 반영 후의 가져온 다이브 전체(최신순).
        var importedLogs: [ImportedDiveLog]
        var added: Int
        var duplicates: Int
        /// v2.2 (io): 중복으로 버린 후보의 ID — CloudKit 내려받기가 '이미 판정한 다른 기기의 사본'으로 기억한다
        ///   (ImportedDiveCloudSync.knownDuplicatesAfterSync). 가져오기 화면은 수만 쓴다.
        var duplicateIDs: [UUID] = []
    }

    static func merge(candidates: [ImportedDiveLog], imported: [ImportedDiveLog], logs: [DiveLog]) -> Outcome {
        let partition = ImportedDiveDuplicateDetector.partition(
            candidates: candidates, existing: existingKeys(logs: logs, imported: imported))
        let merged = partition.fresh.isEmpty ? imported : (imported + partition.fresh).sorted { $0.date > $1.date }
        return Outcome(importedLogs: merged, added: partition.fresh.count, duplicates: partition.duplicates.count,
                       duplicateIDs: partition.duplicates.map(\.id))
    }

    static func removing(id: UUID, from imported: [ImportedDiveLog]) -> [ImportedDiveLog] {
        imported.filter { $0.id != id }
    }

    /// v2.2 (io 리뷰): 로그북 통계에 넣을 가져온 다이브 — 이 앱의 로그와 같은 다이브(가져오기 병합과 **같은** 판정,
    ///   `ImportedDiveDuplicateDetector.isDuplicate`)는 뺀다.
    ///   중복 판정은 가져올 때 한 번뿐이라, 같은 다이브가 **나중에** `logs`에 들어오면 두 목록에 한 번씩 남는다 — 새 iPhone에서
    ///   예전 기기의 DiveCore UDDF를 먼저 열었는데 iCloud 복원이 뒤에 끝나면 40개 다이브가 80개로 세졌다. 어느 목록이 먼저
    ///   채워졌든 통계가 한 번만 세도록 여기서 거른다. 가져온 목록 자체는 바꾸지 않는다(사용자의 기록 — 지울지는 사용자가 정한다).
    ///   시작 허용 오차는 `maxStartToleranceSec`을 넘지 않으므로 시작 시각으로 정렬한 로그에서 그 창 안의 것만 비교한다
    ///   (통계는 화면을 그릴 때마다 계산된다 — 전수 비교는 로그 수 × 가져온 수).
    static func excludingAppLogDuplicates(_ imported: [ImportedDiveLog], logs: [DiveLog]) -> [ImportedDiveLog] {
        guard !imported.isEmpty, !logs.isEmpty else { return imported }
        let keys = logs.map { (start: $0.date, duration: $0.duration) }.sorted { $0.start < $1.start }
        let window = ImportedDiveDuplicateDetector.maxStartToleranceSec
        return imported.filter { dive in
            let earliest = dive.date.addingTimeInterval(-window)
            let latest = dive.date.addingTimeInterval(window)
            var lo = 0, hi = keys.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if keys[mid].start < earliest { lo = mid + 1 } else { hi = mid }
            }
            var i = lo
            while i < keys.count, keys[i].start <= latest {
                if ImportedDiveDuplicateDetector.isDuplicate(startA: dive.date, durationA: dive.duration,
                                                             startB: keys[i].start, durationB: keys[i].duration) {
                    return false
                }
                i += 1
            }
            return true
        }
    }
}

/// 가져온 다이브 파일 로드 상태. **`.loaded`일 때만 파일에 쓴다** — 로드가 끝나기 전이나 읽기에 실패했을 때
/// 가져오기·삭제가 저장을 하면, 메모리의 빈(또는 일부) 목록이 파일에 있던 기록을 덮어쓴다.
nonisolated enum ImportedLogsLoadState: Equatable {
    /// 아직 읽지 않았다(시작 전, 또는 로그아웃·계정 전환으로 비웠다).
    case idle
    case loading
    /// 메모리가 파일과 같다.
    case loaded
    /// 파일은 있는데 읽지 못했다(첫 잠금 해제 전 데이터 보호, I/O 오류). 쓰지 않고, 화면이 다시 열릴 때 재시도한다.
    case unreadable
}

// MARK: - Local store (file)

/// 가져온 다이브 저장의 순번 — 메인 액터에서만 증가한다(뷰모델 저장·계정 삭제 둘 다 메인에서 부른다).
@MainActor
enum ImportedDiveLogRevision {
    private static var current = 0
    static func next() -> Int {
        current += 1
        return current
    }
}

/// 가져온 다이브의 로컬 저장소 — Application Support/importedDiveLogs.v1.json.
///
/// 쓰기는 이 actor 하나로 직렬화된다. 계정 삭제(`deleteAll`)가 앞서 큐에 들어간 쓰기보다 먼저 끝나 파일이
/// 되살아나는 일이 없다. 삭제 **뒤에** 새 쓰기가 들어오지 않게 하는 것은 호출자(뷰모델)의 몫이다 —
/// `dataAccessState == .ready`에서만 저장한다(계정 삭제는 먼저 `.deleting`으로 바꾼다).
actor ImportedDiveLogStore {
    static let shared = ImportedDiveLogStore()

    /// 저장 파일 이름. 계정 삭제·소유권 판정(AuthManager)이 이 이름을 쓴다 — 손으로 다시 적지 말 것.
    nonisolated static let fileName = "importedDiveLogs.v1.json"
    /// 손상 격리본 — 계정 삭제가 함께 지운다.
    nonisolated static let corruptFileName = "importedDiveLogs.v1.corrupt.json"
    /// v2.2 (io): CloudKit 동기화용 삭제 툼스톤(ImportedDiveCloudTombstone) — 계정 삭제가 함께 지운다.
    ///   ImportedDiveCloudSync.fieldsDeployed가 false이면 만들어지지 않는다(2.2 cloudon부터 열림).
    nonisolated static let cloudTombstoneFileName = "importedDiveLogs.v1.cloud-deletions.json"
    /// v2.2 (io 리뷰): 내려받았다가 이 기기의 기록과 중복이라 버린 클라우드 레코드 ID — 다음 동기화가 같은 본문(1 Hz 프로파일)을
    ///   다시 내려받지 않게. 계정 삭제가 함께 지운다. 게이트가 꺼져 있는 동안에는 만들어지지 않는다.
    nonisolated static let cloudDuplicateFileName = "importedDiveLogs.v1.cloud-duplicates.json"

    nonisolated static func defaultDirectory() -> URL? {
        try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                     appropriateFor: nil, create: true)
    }

    nonisolated static func fileURL(in directory: URL? = defaultDirectory()) -> URL? {
        directory?.appendingPathComponent(fileName, isDirectory: false)
    }

    /// 계정 삭제가 지워야 하는 모든 파일(정상본 + 격리본 + v2.2 io의 CloudKit 삭제 툼스톤 + 중복으로 버린 클라우드 레코드 ID).
    nonisolated static func allFileURLs(in directory: URL? = defaultDirectory()) -> [URL] {
        guard let directory else { return [] }
        return [fileName, corruptFileName, cloudTombstoneFileName, cloudDuplicateFileName]
            .map { directory.appendingPathComponent($0, isDirectory: false) }
    }

    /// 로컬에 가져온 다이브 파일이 하나라도 있는가 — 소유권 판정(hasLegacyLocalPayload)용.
    nonisolated static func hasAnyFile(in directory: URL? = defaultDirectory()) -> Bool {
        allFileURLs(in: directory).contains { FileManager.default.fileExists(atPath: $0.path) }
    }

    enum LoadResult: Equatable {
        case empty
        case loaded([ImportedDiveLog])
        /// 일부 레코드만 읽혔다 — 원본은 격리본으로 옮겼다.
        case salvaged([ImportedDiveLog], lost: Int)
        /// 파일은 있는데 읽지 못했다(데이터 보호·I/O). **없는 것과 다르다** — `.empty`로 보면 다음 저장이 파일을 덮는다.
        case unreadable
    }

    /// 동기 읽기 — 테스트와 `readFromDisk()`가 부른다. 손상되면 격리본으로 옮겨, 다음 저장이 남은 레코드를 덮지 않게 한다.
    ///   앱에서는 메인에서 부르지 않는다: 샘플까지 든 파일(50 MB UDDF 한 번이면 약 20 MB, 가져올 때마다 누적)을
    ///   메인에서 디코드하면 실행·로그인마다 화면이 멈춘다.
    nonisolated static func load(from directory: URL? = defaultDirectory()) -> LoadResult {
        guard let url = fileURL(in: directory) else { return .empty }
        guard FileManager.default.fileExists(atPath: url.path) else { return .empty }
        guard let data = try? Data(contentsOf: url) else { return .unreadable }
        if let logs = try? JSONDecoder().decode([ImportedDiveLog].self, from: data) {
            return logs.isEmpty ? .empty : .loaded(logs)
        }
        let salvage = (try? JSONDecoder().decode([Failable].self, from: data)) ?? []
        let recovered = salvage.compactMap(\.value)
        quarantine(url, in: directory)
        return .salvaged(recovered, lost: max(0, salvage.count - recovered.count))
    }

    private nonisolated static func quarantine(_ url: URL, in directory: URL?) {
        guard let directory else { return }
        let dst = directory.appendingPathComponent(corruptFileName, isDirectory: false)
        try? FileManager.default.removeItem(at: dst)
        try? FileManager.default.moveItem(at: url, to: dst)
    }

    private struct Failable: Decodable {
        let value: ImportedDiveLog?
        init(from decoder: Decoder) throws {
            value = try? decoder.singleValueContainer().decode(ImportedDiveLog.self)
        }
    }

    /// 메인 밖 읽기 — 이 actor에서 돌아 저장·계정 삭제와 직렬화된다(읽는 도중 격리본 이동과 삭제가 엇갈리지 않게).
    func readFromDisk(in directory: URL? = ImportedDiveLogStore.defaultDirectory()) -> LoadResult {
        Self.load(from: directory)
    }

    /// 마지막으로 반영한 쓰기의 순번. 분리된 Task들이 actor에 도착하는 순서는 보장되지 않으므로, 더 오래된 스냅숏이
    /// 나중에 도착해 새 저장(또는 계정 삭제)을 덮는 일을 순번으로 막는다.
    private var lastAppliedRevision = 0

    /// 원자적 저장. 빈 배열이면 파일을 지운다(흔적을 남기지 않는다 — 소유권 판정이 '자료 있음'으로 읽지 않게).
    /// - revision: `ImportedDiveLogRevision.next()` — 이미 반영한 순번보다 오래된 쓰기는 버린다.
    func save(_ logs: [ImportedDiveLog], revision: Int,
              in directory: URL? = ImportedDiveLogStore.defaultDirectory()) throws {
        guard revision > lastAppliedRevision else { return }
        lastAppliedRevision = revision
        guard let url = Self.fileURL(in: directory) else { return }
        if logs.isEmpty {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            return
        }
        let data = try JSONEncoder().encode(logs)
        try data.write(to: url, options: [.atomic])
    }

    /// 계정 삭제 — 정상본과 격리본을 모두 지운다. 실패는 던진다(호출자가 `.localCleanupFailed`로 알린다).
    /// 이 순번 이전에 만들어진 저장이 뒤늦게 도착해도 파일을 되살리지 못한다.
    func deleteAll(revision: Int, in directory: URL? = ImportedDiveLogStore.defaultDirectory()) throws {
        lastAppliedRevision = max(lastAppliedRevision, revision)
        lastDeleteAllRevision = max(lastDeleteAllRevision, revision)
        try Self.deleteFiles(in: directory)
    }

    // MARK: CloudKit deletion tombstones (v2.2 io)

    /// 마지막 계정 삭제의 순번 — 그보다 오래된 툼스톤 추가는 버린다(삭제한 파일을 되살리지 않게).
    ///   툼스톤은 '추가'라서 저장본과 달리 서로의 순서로는 버리지 않는다(늦게 온 추가도 합친다).
    private var lastDeleteAllRevision = 0

    /// 툼스톤을 기존 파일과 합쳐 쓴다(같은 ID는 먼저 지운 시각을 남긴다).
    func appendCloudTombstones(_ new: [ImportedDiveCloudTombstone], revision: Int,
                               in directory: URL? = ImportedDiveLogStore.defaultDirectory()) throws {
        guard revision > lastDeleteAllRevision, !new.isEmpty else { return }
        guard let directory else { return }
        var byID: [UUID: ImportedDiveCloudTombstone] = [:]
        for t in Self.loadCloudTombstones(from: directory) + new {
            if let existing = byID[t.id], existing.deletedAt <= t.deletedAt { continue }
            byID[t.id] = t
        }
        let merged = byID.values.sorted { $0.deletedAt < $1.deletedAt }
        let url = directory.appendingPathComponent(Self.cloudTombstoneFileName, isDirectory: false)
        try JSONEncoder().encode(merged).write(to: url, options: [.atomic])
    }

    func readCloudTombstones(in directory: URL? = ImportedDiveLogStore.defaultDirectory()) -> [ImportedDiveCloudTombstone] {
        Self.loadCloudTombstones(from: directory)
    }

    /// 동기 읽기(테스트·actor 내부). 없거나 읽을 수 없으면 빈 목록 — 툼스톤이 빠지면 최악의 경우 지운 다이브가
    /// 다른 기기에서 다시 내려오는 것이고(사용자가 다시 지울 수 있다), 로그를 잃지는 않는다.
    nonisolated static func loadCloudTombstones(from directory: URL? = defaultDirectory()) -> [ImportedDiveCloudTombstone] {
        guard let directory else { return [] }
        let url = directory.appendingPathComponent(cloudTombstoneFileName, isDirectory: false)
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([ImportedDiveCloudTombstone].self, from: data)) ?? []
    }

    // MARK: CloudKit duplicates rejected on download (v2.2 io review)

    /// 마지막으로 반영한 중복 ID 집합 쓰기의 순번 — 이 집합은 **스냅숏**이라(가지치기 포함) 늦게 온 옛 쓰기는 버린다.
    private var lastDuplicateRevision = 0

    /// 중복으로 버린 클라우드 레코드 ID 집합을 통째로 쓴다(빈 집합이면 파일을 지운다). 계정 삭제 뒤의 옛 쓰기는 버린다.
    func saveCloudDuplicates(_ ids: Set<UUID>, revision: Int,
                             in directory: URL? = ImportedDiveLogStore.defaultDirectory()) throws {
        guard revision > lastDeleteAllRevision, revision > lastDuplicateRevision else { return }
        lastDuplicateRevision = revision
        guard let directory else { return }
        let url = directory.appendingPathComponent(Self.cloudDuplicateFileName, isDirectory: false)
        if ids.isEmpty {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            return
        }
        let strings = ids.map(\.uuidString).sorted()
        try JSONEncoder().encode(strings).write(to: url, options: [.atomic])
    }

    func readCloudDuplicates(in directory: URL? = ImportedDiveLogStore.defaultDirectory()) -> Set<UUID> {
        Self.loadCloudDuplicates(from: directory)
    }

    /// 동기 읽기(테스트·actor 내부). 없거나 읽을 수 없으면 빈 집합 — 최악의 경우 중복 사본을 한 번 더 내려받아 다시 버린다
    ///   (기록을 잃지는 않는다). 문자열로 읽어 잘못된 항목 하나가 집합 전체를 버리지 않게 한다.
    nonisolated static func loadCloudDuplicates(from directory: URL? = defaultDirectory()) -> Set<UUID> {
        guard let directory else { return [] }
        let url = directory.appendingPathComponent(cloudDuplicateFileName, isDirectory: false)
        guard let data = try? Data(contentsOf: url),
              let strings = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(strings.compactMap(UUID.init(uuidString:)))
    }

    /// actor 밖에서도 쓸 수 있는 동기 삭제(테스트·계정 삭제 재시도). 멱등.
    nonisolated static func deleteFiles(in directory: URL?, fileManager: FileManager = .default) throws {
        for url in allFileURLs(in: directory) where fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
    }
}
#endif
