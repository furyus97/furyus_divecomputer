//
//  UDDFImporter.swift
//  DiveComputer (iPhone)
//
//  v2.2 (lane A): UDDF(Universal Dive Data Format) 3.x 가져오기 — Subsurface·다른 컴퓨터의 다이브를 읽는다.
//
//  XMLParser 스트리밍이라 수천 개 다이브가 든 로그북 파일도 메모리에 DOM을 만들지 않는다.
//  **관대하게 읽는다**: 선택 요소가 빠져도(평균 수심·수온·기체·장소·메모) 다이브를 버리지 않고, 날짜와 다이브 시간,
//  그리고 최대 수심(또는 수심 샘플)만 있으면 받는다. 셋 중 하나라도 없으면 그 다이브만 '읽을 수 없음'으로 센다.
//
//  단위 — UDDF는 SI다(수심 m · 시간 s · 온도 K · 압력 Pa · 탱크 부피 m³ · 기체 비율 0–1). 실제 파일에는
//  이를 어긴 것이 흔하다(Subsurface는 탱크 부피를 L로, 일부 도구는 온도를 °C로, 압력을 bar로 쓴다). 값의 크기로
//  판별한다 — 물속 온도가 150 K 이하이거나 150 °C 이상일 수는 없고, 탱크 압력이 10 000 bar를 넘을 수는 없다.
//
//  시각 — UDDF datetime은 ISO 8601이다. 오프셋이 있으면(이 앱의 내보내기가 그렇다) 그대로 쓰고 **그 오프셋을 다이브의
//  시간대로 보존한다**(ImportedDiveLog.utcOffsetSeconds, 2.2 lane timezone — 표시는 그 현지 시각). 없으면(Subsurface 등
//  대부분) 절대 시각을 얻기 위해 이 기기의 시간대로 해석하되 **시간대는 nil로 둔다 — 추측하지 않는다**(오너 결정 §8).
//  대신 파일에 적힌 벽시계를 보존한다(ImportedDiveLog.wallClockOffsetSeconds, 2.2 lane timezone 리뷰 #2): 표시·내보내기가
//  어느 기기 시간대에서든 파일의 10:30을 10:30으로 적는다. 벽시계를 그대로 두는 것은 시간대를 지어내는 일이 아니다 —
//  상세 화면은 계속 '시간대 정보 없음'이라고 말한다. Subsurface도 오프셋을 무시하고 벽시계 시각만 읽는다.
//  알려진 한계: 오프셋 없는 파일에는 다이브 당시의 시간대가 없다. 그래서 절대 시각은 가져온 기기의 시간대로 정한 값이고,
//  같은 다이브를 워치로도 기록했다면 중복 판정(시작 ±30 s–3 분)이 시차만큼 빗나가 두 번 들어갈 수 있다.
//

#if os(iOS)
import Foundation

nonisolated enum UDDFImportError: Error, Equatable {
    /// 파일을 열 수 없다(권한·읽기 실패).
    case unreadableFile
    /// 너무 크다.
    case tooLarge
    /// XML이 아니거나 처음부터 손상됐다.
    case notXML
    /// XML이지만 UDDF가 아니다(루트가 <uddf>가 아님).
    case notUDDF
    /// UDDF지만 다이브가 하나도 없다.
    case noDives

    /// 사용자에게 보이는 설명 — 쉬운 말로. 키는 14개 로케일 전부에 있다.
    var messageKey: String {
        switch self {
        case .unreadableFile: return "import.error.unreadable_file"
        case .tooLarge:       return "import.error.too_large"
        case .notXML:         return "import.error.not_xml"
        case .notUDDF:        return "import.error.not_uddf"
        case .noDives:        return "import.error.no_dives"
        }
    }
}

nonisolated struct UDDFImportResult {
    var generatorName: String
    /// v2.2 (io): generator의 <version> — 원본 소프트웨어 식별(없으면 nil).
    var generatorVersion: String? = nil
    var dives: [ImportedDiveLog]
    /// 날짜·시간·수심 중 필수 값이 없어 받지 못한 다이브 수.
    var unreadableDiveCount: Int
    /// 파일이 중간에 끊겼다(그 앞까지 읽은 다이브는 dives에 있다).
    var fileWasIncomplete: Bool
}

nonisolated enum UDDFImporter {
    /// 50 MB — 1 Hz 프로파일 수천 개를 담은 로그북도 넉넉히 들어간다. 그 이상은 손상이나 다른 파일일 가능성이 높다.
    static let maxFileBytes = 50 * 1024 * 1024
    /// 다이브당 샘플 상한. 넘으면 고르게 솎되 최대 수심 샘플은 남긴다(저장 파일이 무한정 커지지 않게).
    static let maxSamplesPerDive = 20_000

    static func parse(data: Data,
                      fileName: String,
                      importedAt: Date = Date(),
                      defaultTimeZone: TimeZone = .current) throws -> UDDFImportResult {
        guard data.count <= maxFileBytes else { throw UDDFImportError.tooLarge }
        guard !data.isEmpty else { throw UDDFImportError.notXML }
        let delegate = UDDFParserDelegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        let ok = parser.parse()

        if delegate.rootWasNotUDDF { throw UDDFImportError.notUDDF }
        if !delegate.sawRoot { throw UDDFImportError.notXML }

        var dives: [ImportedDiveLog] = []
        var unreadable = 0
        for draft in delegate.dives {
            if let dive = build(draft, context: delegate, fileName: fileName,
                                importedAt: importedAt, defaultTimeZone: defaultTimeZone) {
                dives.append(dive)
            } else {
                unreadable += 1
            }
        }
        if dives.isEmpty && unreadable == 0 {
            // 루트는 UDDF인데 다이브가 없다 — 끊긴 파일이면 손상, 아니면 빈 로그북.
            throw ok ? UDDFImportError.noDives : UDDFImportError.notXML
        }
        dives.sort { $0.date < $1.date }
        return UDDFImportResult(generatorName: delegate.generatorName,
                                generatorVersion: delegate.generatorVersion,
                                dives: dives,
                                unreadableDiveCount: unreadable,
                                fileWasIncomplete: !ok)
    }

    // MARK: - Value parsing (tolerant)

    static func number(_ text: String?) -> Double? {
        guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if let v = Double(raw), v.isFinite { return v }
        // 일부 도구가 쉼표 소수점을 쓴다 — 그룹 구분자가 없는 단일 쉼표만 받는다.
        if raw.filter({ $0 == "," }).count == 1, !raw.contains("."),
           let v = Double(raw.replacingOccurrences(of: ",", with: ".")), v.isFinite { return v }
        return nil
    }

    /// K(규격) 또는 °C(흔한 위반) → °C.
    static func celsius(fromUDDF value: Double) -> Double? {
        // 정확히 0은 '값 없음'이다 — 일부 도구가 빈 수온을 0으로 쓴다(0 K는 불가능하고, 0.0 °C 정각은 거의 없다).
        if value == 0 { return nil }
        if value > 150 { return value - 273.15 }        // 켈빈
        if value >= -5 && value <= 60 { return value }  // 이미 섭씨
        return nil
    }

    /// Pa(규격) 또는 bar(흔한 위반) → bar.
    static func bar(fromUDDF value: Double) -> Double? {
        if value > 10_000 { return value / 100_000 }    // 파스칼
        if value >= 0 && value <= 500 { return value }  // 이미 bar
        return nil
    }

    /// m³(규격) 또는 L(Subsurface) → L.
    static func liters(fromUDDF value: Double) -> Double? {
        guard value > 0 else { return nil }
        return value < 1 ? value * 1000 : value
    }

    /// 0–1 비율(규격) 또는 백분율 → %.
    static func percent(fromUDDF value: Double) -> Double? {
        guard value >= 0 else { return nil }
        let p = value <= 1 ? value * 100 : value
        return p <= 100 ? p : nil
    }

    private static let dateRegex = try! NSRegularExpression(
        pattern: #"^(\d{4})-?(\d{2})-?(\d{2})(?:[T ](\d{2}):?(\d{2})(?::?(\d{2})(?:[.,](\d+))?)?)?\s*(Z|[+-]\d{2}(?::?\d{2})?)?$"#)

    /// ISO 8601 datetime. 오프셋이 없으면 defaultTimeZone(이 기기)으로 해석한다.
    static func date(_ text: String?, defaultTimeZone: TimeZone) -> Date? {
        dateAndOffset(text, defaultTimeZone: defaultTimeZone)?.date
    }

    /// 2.2 (lane timezone): 절대 시각 + **원본에 있던** UTC 오프셋(초). 'Z'는 0, '+09:00'은 32400, 오프셋이 없으면 nil —
    ///   defaultTimeZone은 절대 시각을 얻는 데만 쓰고, 다이브의 시간대로 저장하지 않는다(추측 금지).
    static func dateAndOffset(_ text: String?, defaultTimeZone: TimeZone) -> (date: Date, utcOffsetSeconds: Int?)? {
        guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let ns = raw as NSString
        guard let m = dateRegex.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func group(_ i: Int) -> String? {
            let r = m.range(at: i)
            return r.location == NSNotFound ? nil : ns.substring(with: r)
        }
        var comps = DateComponents()
        comps.year = Int(group(1) ?? "")
        comps.month = Int(group(2) ?? "")
        comps.day = Int(group(3) ?? "")
        comps.hour = Int(group(4) ?? "0") ?? 0
        comps.minute = Int(group(5) ?? "0") ?? 0
        comps.second = Int(group(6) ?? "0") ?? 0
        if let frac = group(7), let f = Double("0." + frac) { comps.nanosecond = Int(f * 1_000_000_000) }
        var tz = defaultTimeZone
        var parsedOffset: Int? = nil   // 2.2 (lane timezone): 원본에 있던 오프셋만
        if let off = group(8) {
            if off == "Z" {
                tz = TimeZone(secondsFromGMT: 0) ?? defaultTimeZone
                parsedOffset = 0
            } else {
                let sign = off.hasPrefix("-") ? -1 : 1
                let digits = off.dropFirst().replacingOccurrences(of: ":", with: "")
                let h = Int(digits.prefix(2)) ?? 0
                let mm = digits.count >= 4 ? (Int(digits.suffix(2)) ?? 0) : 0
                let seconds = sign * (h * 3600 + mm * 60)
                if let parsed = TimeZone(secondsFromGMT: seconds), DiveTimeZoneStamp.isValidOffset(seconds) {
                    tz = parsed
                    parsedOffset = seconds
                }
            }
        }
        guard let month = comps.month, (1...12).contains(month),
              let day = comps.day, (1...31).contains(day) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        comps.timeZone = tz
        guard let date = cal.date(from: comps) else { return nil }
        return (date, parsedOffset)
    }

    /// 2.2 (lane timezone 리뷰 #2): 오프셋 없는 datetime의 벽시계 기준(초) — 같은 글자를 UTC로 읽은 순간 − `start`.
    ///   `start + 기준`을 UTC로 적으면 파일의 글자가 그대로 돌아온다. 기기 시간대의 오프셋을 그대로 쓰지 않는 이유: 서머타임
    ///   공백(존재하지 않는 02:30)에서 달력이 시각을 옮기므로 한 시간 어긋난다. 오프셋이 있는 글자에는 부르지 않는다.
    static func floatingWallClockOffset(_ text: String?, start: Date) -> Int? {
        guard let utc = TimeZone(secondsFromGMT: 0),
              let asUTC = date(text, defaultTimeZone: utc) else { return nil }
        let seconds = Int(asUTC.timeIntervalSince(start).rounded())
        return DiveTimeZoneStamp.isValidOffset(seconds) ? seconds : nil
    }

    // MARK: - Draft → ImportedDiveLog

    private static func build(_ d: DiveDraft,
                              context: UDDFParserDelegate,
                              fileName: String,
                              importedAt: Date,
                              defaultTimeZone: TimeZone) -> ImportedDiveLog? {
        guard let parsedStart = dateAndOffset(d.datetime, defaultTimeZone: defaultTimeZone) else { return nil }
        let start = parsedStart.date

        // 샘플 — divetime 순으로(간격은 고르지 않을 수 있다). 같은 시각이 반복되면 마지막 값.
        var byTime: [Double: ImportedDiveSample] = [:]
        for w in d.waypoints {
            guard let t = w.time, t >= 0, let depth = w.depth else { continue }
            byTime[t] = ImportedDiveSample(t: t, depth: max(0, depth),
                                           temperature: w.temperature, pressure: w.pressure)
        }
        var samples = byTime.values.sorted { $0.t < $1.t }
        if samples.count > maxSamplesPerDive { samples = thin(samples, to: maxSamplesPerDive) }

        let duration = d.duration ?? samples.last?.t ?? 0
        guard duration > 0 else { return nil }
        let sampleMax = samples.map(\.depth).max()
        guard let maxDepth = d.greatestDepth ?? sampleMax else { return nil }

        let avgDepth = d.averageDepth ?? timeWeightedAverageDepth(samples)

        let sampleTemps = samples.compactMap(\.temperature)
        var tempMin = sampleTemps.min()
        if let lowest = d.lowestTemperature { tempMin = min(tempMin ?? lowest, lowest) }
        let tempMax = sampleTemps.max()   // 최저 수온 하나만 있으면 최고는 모른다(같은 값으로 채우지 않는다)
        let tempAvg = sampleTemps.isEmpty ? nil : sampleTemps.reduce(0, +) / Double(sampleTemps.count)

        // 기체 — 첫 탱크의 링크 중 **기체 정의(mix)를 가리키는 것**, 없으면 첫 switchmix. tankdata에는 탱크 ref와
        //   mix ref가 함께 올 수 있다 — 순서와 무관하게 mix를 고른다(마지막 ref가 이기면 탱크 ref가 뒤일 때 기체를 잃는다).
        let tank = d.tanks.first
        let mixRef = tank?.linkRefs.first(where: { context.mixes[$0] != nil })
            ?? d.waypoints.lazy.compactMap(\.switchMixRef).first
        let mix = mixRef.flatMap { context.mixes[$0] }

        let samplePressures = samples.compactMap(\.pressure).filter { $0 > 0 }
        let startBar = tank?.pressureBegin ?? samplePressures.first
        let endBar = tank?.pressureEnd ?? (samplePressures.count >= 2 ? samplePressures.last : nil)

        // 장소·버디 — informationbeforedive의 link ref를 정의와 맞춘다.
        let site = d.links.lazy.compactMap { context.sites[$0] }.first
        let buddies = d.links.compactMap { context.buddies[$0] }.filter { !$0.isEmpty }
        let computer = d.links.lazy.compactMap { context.computers[$0] }.first
            ?? (context.computers.count == 1 ? context.computers.values.first : nil)

        return ImportedDiveLog(
            importedAt: importedAt,
            sourceName: context.generatorName,
            sourceFileName: fileName,
            sourceDiveID: d.id,
            sourceComputer: computer,
            sourceFormat: ImportedDiveSourceFormat.uddf,
            sourceSoftwareVersion: context.generatorVersion,
            date: start,
            duration: duration,
            maxDepth: max(0, maxDepth),
            avgDepth: avgDepth.map { max(0, $0) },
            waterTempMin: tempMin,
            waterTempMax: tempMax,
            waterTempAvg: tempAvg,
            oxygenPercent: mix?.o2,
            heliumPercent: mix?.he,
            tankVolumeLiters: tank?.volumeLiters,
            startBar: startBar,
            endBar: endBar,
            siteName: site?.name ?? site?.location,
            latitude: site?.latitude,
            longitude: site?.longitude,
            notes: d.notes.joined(separator: "\n"),
            buddy: buddies.joined(separator: ", "),
            diveNumber: d.diveNumber,
            samples: samples,
            utcOffsetSeconds: parsedStart.utcOffsetSeconds,   // 2.2 (lane timezone): 원본에 있을 때만
            // 2.2 (lane timezone 리뷰 #2): 오프셋이 없으면 파일의 벽시계를 보존한다(시간대 주장이 아니다).
            wallClockOffsetSeconds: parsedStart.utcOffsetSeconds == nil ? floatingWallClockOffset(d.datetime, start: start) : nil
        )
    }

    /// 사다리꼴 적분 시간가중 평균 수심 — 샘플 간격이 고르지 않으므로 인덱스 평균을 쓰지 않는다.
    static func timeWeightedAverageDepth(_ samples: [ImportedDiveSample]) -> Double? {
        guard samples.count >= 2, let first = samples.first, let last = samples.last, last.t > first.t else { return nil }
        var area = 0.0
        for i in 1..<samples.count {
            let dt = samples[i].t - samples[i - 1].t
            area += dt * (samples[i].depth + samples[i - 1].depth) / 2
        }
        return area / (last.t - first.t)
    }

    /// 고르게 솎되 최대 수심 샘플은 반드시 남긴다.
    static func thin(_ samples: [ImportedDiveSample], to limit: Int) -> [ImportedDiveSample] {
        guard samples.count > limit, limit >= 2 else { return samples }
        let step = Double(samples.count - 1) / Double(limit - 1)
        var picked = Set((0..<limit).map { Int((Double($0) * step).rounded()) })
        if let deepest = samples.indices.max(by: { samples[$0].depth < samples[$1].depth }) { picked.insert(deepest) }
        return picked.sorted().map { samples[$0] }
    }
}

// MARK: - Parser

nonisolated struct MixDraft { var id = ""; var name: String?; var o2: Double?; var he: Double? }
nonisolated struct SiteDraft { var id = ""; var name: String?; var location: String?; var latitude: Double?; var longitude: Double? }
nonisolated struct WaypointDraft { var time: Double?; var depth: Double?; var temperature: Double?; var pressure: Double?; var switchMixRef: String? }
nonisolated struct TankDraft { var linkRefs: [String] = []; var volumeLiters: Double?; var pressureBegin: Double?; var pressureEnd: Double? }
nonisolated struct DiveDraft {
    var id: String?
    var datetime: String?
    var diveNumber: Int?
    var links: [String] = []
    var tanks: [TankDraft] = []
    var waypoints: [WaypointDraft] = []
    var greatestDepth: Double?
    var averageDepth: Double?
    var duration: Double?
    var lowestTemperature: Double?
    var notes: [String] = []
}

nonisolated final class UDDFParserDelegate: NSObject, XMLParserDelegate {
    private(set) var sawRoot = false
    private(set) var rootWasNotUDDF = false
    private(set) var generatorName = ""
    /// v2.2 (io): <generator><version> — 비어 있으면 nil.
    private(set) var generatorVersion: String?
    private(set) var mixes: [String: (o2: Double?, he: Double?)] = [:]
    private(set) var sites: [String: SiteDraft] = [:]
    private(set) var buddies: [String: String] = [:]
    private(set) var computers: [String: String] = [:]
    private(set) var dives: [DiveDraft] = []

    private var path: [String] = []
    private var text = ""

    private var mix: MixDraft?
    private var site: SiteDraft?
    private var buddyID: String?
    private var buddyNames: [String: String] = [:]
    private var computerID: String?
    private var computerName: String?
    private var computerModel: String?
    private var dive: DiveDraft?
    private var tank: TankDraft?
    private var waypoint: WaypointDraft?

    private func inside(_ name: String) -> Bool { path.contains(name) }
    private var parent: String? { path.count >= 2 ? path[path.count - 2] : nil }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let name = localName(elementName)
        if path.isEmpty {
            guard name == "uddf" else {
                rootWasNotUDDF = true
                parser.abortParsing()
                return
            }
            sawRoot = true
        }
        path.append(name)
        text = ""
        let id = attributeDict["id"]
        let ref = attributeDict["ref"]

        switch name {
        case "mix" where inside("gasdefinitions"):
            mix = MixDraft(id: id ?? "")
        case "site" where inside("divesite"):
            site = SiteDraft(id: id ?? "")
        case "buddy" where inside("diver"):
            buddyID = id ?? ""
            buddyNames = [:]
        case "divecomputer" where inside("owner") && buddyID == nil:
            computerID = id ?? ""
            computerName = nil
            computerModel = nil
        case "dive" where inside("profiledata"):
            dive = DiveDraft(id: id)
        case "tankdata" where dive != nil:
            tank = TankDraft()
        case "waypoint" where dive != nil:
            waypoint = WaypointDraft()
        case "link":
            guard let ref else { break }
            if tank != nil {
                tank?.linkRefs.append(ref)
            } else if dive != nil {
                dive?.links.append(ref)
            }
        case "switchmix":
            if waypoint != nil, waypoint?.switchMixRef == nil { waypoint?.switchMixRef = ref }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let s = String(data: CDATABlock, encoding: .utf8) { text += s }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        let name = localName(elementName)
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let par = parent
        defer {
            if !path.isEmpty { path.removeLast() }
            text = ""
        }

        // generator
        if name == "name", par == "generator", path.count == 3 {
            generatorName = value
            return
        }
        if name == "version", par == "generator", path.count == 3 {
            generatorVersion = value.isEmpty ? nil : value
            return
        }

        // gas mix
        if mix != nil {
            switch name {
            case "name" where par == "mix": mix?.name = value
            case "o2" where par == "mix": mix?.o2 = UDDFImporter.number(value).flatMap(UDDFImporter.percent)
            case "he" where par == "mix": mix?.he = UDDFImporter.number(value).flatMap(UDDFImporter.percent)
            case "mix":
                if let m = mix, !m.id.isEmpty { mixes[m.id] = (m.o2, m.he) }
                mix = nil
            default: break
            }
            return
        }

        // site
        if site != nil {
            switch name {
            case "name" where par == "site": site?.name = value.isEmpty ? nil : value
            case "location" where par == "geography": site?.location = value.isEmpty ? nil : value
            case "latitude" where par == "geography":
                site?.latitude = UDDFImporter.number(value).flatMap { abs($0) <= 90 ? $0 : nil }
            case "longitude" where par == "geography":
                site?.longitude = UDDFImporter.number(value).flatMap { abs($0) <= 180 ? $0 : nil }
            case "site":
                if let s = site, !s.id.isEmpty { sites[s.id] = s }
                site = nil
            default: break
            }
            return
        }

        // buddy
        if let bid = buddyID {
            switch name {
            case "firstname", "middlename", "lastname", "nickname":
                if par == "personal", !value.isEmpty { buddyNames[name] = value }
            case "buddy":
                let full = ["firstname", "middlename", "lastname"].compactMap { buddyNames[$0] }.joined(separator: " ")
                let display = full.isEmpty ? (buddyNames["nickname"] ?? "") : full
                if !bid.isEmpty { buddies[bid] = display }
                buddyID = nil
            default: break
            }
            return
        }

        // dive computer (owner equipment)
        if let cid = computerID {
            switch name {
            case "name" where par == "divecomputer": computerName = value.isEmpty ? nil : value
            case "model" where par == "divecomputer": computerModel = value.isEmpty ? nil : value
            case "divecomputer":
                let label = [computerName, computerModel].compactMap { $0 }
                let unique = label.count == 2 && label[0] == label[1] ? [label[0]] : label
                if !cid.isEmpty, !unique.isEmpty { computers[cid] = unique.joined(separator: " · ") }
                computerID = nil
            default: break
            }
            return
        }

        guard dive != nil else { return }

        // waypoint
        if waypoint != nil {
            switch name {
            case "divetime": waypoint?.time = UDDFImporter.number(value)
            case "depth": waypoint?.depth = UDDFImporter.number(value)
            case "temperature": waypoint?.temperature = UDDFImporter.number(value).flatMap(UDDFImporter.celsius)
            case "tankpressure": waypoint?.pressure = UDDFImporter.number(value).flatMap(UDDFImporter.bar)
            case "waypoint":
                if let w = waypoint { dive?.waypoints.append(w) }
                waypoint = nil
            default: break
            }
            return
        }

        // tank
        if tank != nil {
            switch name {
            case "tankvolume": tank?.volumeLiters = UDDFImporter.number(value).flatMap(UDDFImporter.liters)
            case "tankpressurebegin": tank?.pressureBegin = UDDFImporter.number(value).flatMap(UDDFImporter.bar)
            case "tankpressureend": tank?.pressureEnd = UDDFImporter.number(value).flatMap(UDDFImporter.bar)
            case "tankdata":
                if let t = tank { dive?.tanks.append(t) }
                tank = nil
            default: break
            }
            return
        }

        switch name {
        case "datetime" where inside("informationbeforedive"):
            dive?.datetime = value
        case "divenumber" where inside("informationbeforedive"):
            dive?.diveNumber = Int(value)
        case "greatestdepth" where inside("informationafterdive"):
            dive?.greatestDepth = UDDFImporter.number(value)
        case "averagedepth" where inside("informationafterdive"):
            dive?.averageDepth = UDDFImporter.number(value)
        case "diveduration" where inside("informationafterdive"):
            dive?.duration = UDDFImporter.number(value)
        case "lowesttemperature" where inside("informationafterdive"):
            dive?.lowestTemperature = UDDFImporter.number(value).flatMap(UDDFImporter.celsius)
        case "para" where inside("notes") && inside("informationafterdive"):
            if !value.isEmpty { dive?.notes.append(value) }
        case "dive":
            if let d = dive { dives.append(d) }
            dive = nil
        default:
            break
        }
    }

    /// 네임스페이스 처리를 켜도 접두사가 남는 파서 구현에 대비 — 로컬 이름만, 소문자로.
    private func localName(_ elementName: String) -> String {
        let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
        return local.lowercased()
    }
}
#endif
