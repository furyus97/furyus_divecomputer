//
//  DiveLogExport.swift
//  DiveComputer (iPhone)
//
//  v2.2 (lane A): 다이브 로그 내보내기 — CSV · UDDF 3.2 · JSON 백업.
//
//  원칙
//  - **무료다.** 자기 기록을 가져갈 권리는 구독과 무관하다 — 이 파일도, 화면도 구독 상태를 읽지 않는다.
//  - **추정은 추정이라고 적는다.** 트랜스미터가 없는 워치의 종료압·SAC는 모델 추정이다. CSV는 값 옆에 출처 열
//    (`pressure_source`, `sac_source`)을 두고, UDDF는 '추정' 표시가 없는 형식이라 다이버가 SPG에서 직접 적은
//    압력만 싣는다 — 다른 로그북으로 옮겨 가는 순간 추정치가 측정치로 둔갑하지 않게.
//  - **없는 값은 빈 칸이다, 0이 아니다.** 프리다이빙 세션은 평균 수심을 기록하지 않는다(워치가 0을 적는다).
//    0을 그대로 내보내면 다른 도구가 '평균 0 m'로 읽는다. 종료압 ≤ 1 bar·SAC 0은 앱 전체의 '모름' 센티넬이다
//    (DiveLogGasDisplay) — 같은 규칙으로 비운다.
//  - **추정 경로(dx/dy)는 위치로 내보내지 않는다.** routeSamples의 dx/dy는 수중 추측항법 추정이다. UDDF에는
//    시각(t)·수심만 싣고, 좌표는 실제 GPS인 입수·출수 지점만 쓴다.
//  - **프로파일은 각 샘플의 t로 놓는다.** routeSamples는 간격이 고르지 않다(1시간이 넘으면 앞부분이 2 s 간격).
//    인덱스를 초로 쓰면 긴 다이브의 시간이 틀린다(CLAUDE.md — RouteTimeAxisTests와 같은 계약).
//  - **산소 노출(CNS%·OTU, v2.2 io — 오너 결정 2026-09-27 §3).** CSV는 `cns_end_percent`(%, 다이브 종료 시점, 잔류 포함)·
//    `otu`(이번 다이브)·`o2_exposure_source`(recorded = 워치가 다이브 중 적산 / calculated = 폰이 프로파일로 다시 계산,
//    이전 다이브의 잔류 CNS 없음) — 판정은 로그 상세와 같은 LogOxygenExposure.resolve. 모르면 빈 칸(0이 아니다),
//    소수 1자리 **내림**(워치·상세의 정수 내림과 같은 방향 — 80 % 주의 경계를 반올림으로 넘지 않게).
//    UDDF 3.2에서 CNS·OTU를 담는 표준 요소는 waypoint의 `<cns>`(퍼센트)·`<otu>`뿐이다 — informationafterdive에는
//    대응 요소가 없다(3.2.0/3.2.1 명세 확인, 2026-09-27). 그래서 **워치 기록값(recorded)만**, 그 값이 성립하는 시점인
//    **마지막 waypoint(다이브 종료)**에 싣는다. 폰의 계산값은 싣지 않는다 — UDDF에는 '계산값' 표시가 없고, 명세상 이
//    요소는 다이브 컴퓨터가 계산한 값이다(압력 추정치를 싣지 않는 것과 같은 원칙). 샘플이 없는 다이브는 waypoint가 없어
//    싣지 않는다(가짜 waypoint를 만들지 않는다). 비표준 요소는 만들지 않는다.
//    ⚠️ 오너 확인 대기(io 리뷰 1): §3 문구는 "CSV와 UDDF 모두 CNS/OTU 포함"이다. 계산값을 빼면 2.2 이전 워치로 기록한
//    다이브(= 기존 기록 전부)는 UDDF에 CNS/OTU가 없다. 싣는 안은 계산값을 waypoint에 쓰고 출처를 표준 `<notes><para>`에
//    적는 것이지만, 잔류 CNS 없는 값이 다이브 컴퓨터의 종료값처럼 읽히는 문제(§3 허위 정확도 금지)가 남는다 — 두 원칙이
//    부딪혀 레인이 정하지 않았다. 오너가 정할 때까지 기록값만 싣는다(OxygenExposureExportTests가 이 동작을 고정한다).
//    **모델 범위 초과(2.2 통합 w1 — 두 레인의 이음매, 비평 반영).** ppO₂가 1.6 bar를 넘은 다이브의 CNS는 1.6 bar 줄의 속도로만 센
//    **하한**이다(cns 레인 — LogOxygenExposure.Resolved.modelRangeExceeded, 로그 상세는 log.o2.model_range_exceeded 각주로 밝힌다).
//    CSV는 `cns_model_range_exceeded`(yes/no, CNS 값이 없으면 빈 칸) 열로 그 사실을 옮긴다. UDDF에는 '하한' 표시가 없으므로 그런
//    다이브의 `<cns>`는 싣지 않는다 — 위 (A)와 같은 원칙(출처·정밀도 표시 없이 부정확한 값을 표준 요소에 싣지 않는다). `<otu>`는 식대로
//    센 값이라(1.6 bar에서 끊지 않는다 — OxygenToxicity 머리말) 그대로 싣는다. 이 경우도 오너 최종 확인 항목에 포함된다.
//
//  시간대 — 2.2 (lane timezone, 오너 결정 §8): 각 다이브의 시각은 **그 다이브의 현지 시간대**로 벽시계 + 오프셋을 쓴다
//  (DiveLocalTime.displayZone — 워치가 기록한 시간대, 가져온 파일의 오프셋, 2.2 이전 로그는 업데이트 때 고정한 추정).
//  그래서 Subsurface처럼 오프셋을 무시하고 벽시계만 읽는 도구에서도 다이브 현지 시각이 그대로 보인다. 오프셋 없이 가져온
//  다이브는 원본 파일의 벽시계를 **오프셋 없이** 쓴다(CSV utc_offset 빈칸, 리뷰 #2) — 모르는 오프셋을 지어내지 않고, 원본과
//  같은 형식이다. 벽시계도 오프셋도 모르는 다이브만 문서의 `timeZone`(이 기기)으로 적는다. 생성 시각·파일 이름은 이 기기 시간대다.
//

#if os(iOS)
import Foundation

// MARK: - Format & scope

nonisolated enum DiveLogExportFormat: String, CaseIterable, Identifiable {
    case csv, uddf, json

    var id: String { rawValue }
    /// v2.2 (io): .uddf는 UDDFFileType이 단일 권위 — Info.plist 선언·가져오기 선택기·파일 열기와 같은 확장자.
    var fileExtension: String {
        switch self {
        case .csv:  return "csv"
        case .uddf: return UDDFFileType.fileExtension
        case .json: return "json"
        }
    }

    var titleKey: String {
        switch self {
        case .csv:  return "export.format.csv"
        case .uddf: return "export.format.uddf"
        case .json: return "export.format.json"
        }
    }

    var descriptionKey: String {
        switch self {
        case .csv:  return "export.format.csv_desc"
        case .uddf: return "export.format.uddf_desc"
        case .json: return "export.format.json_desc"
        }
    }
}

nonisolated enum DiveLogExportScope: Equatable {
    case all
    /// 달력 날짜 기준(양 끝 포함). 날짜의 시각 부분은 무시한다.
    case dateRange(from: Date, to: Date)
    case single(UUID)
}

/// 선택된 범위의 로그 — 이 앱의 로그와 가져온 다이브는 타입을 섞지 않고 따로 든다.
nonisolated struct DiveLogExportSelection {
    var logs: [DiveLog]
    var imported: [ImportedDiveLog]
    var totalCount: Int { logs.count + imported.count }

    /// UDDF에 실을 수 없는 프리다이빙 세션 수 — `UDDFWriter.document`의 `skippedFreediveSessions`와 **같은 판정**
    /// (`UDDFWriter.isSkippedFreediveSession`). 화면은 이 값으로 개수·버튼·안내를 정한다(빈 .uddf를 조용히 공유하지 않게).
    var uddfSkippedSessionCount: Int {
        logs.reduce(0) { $0 + (UDDFWriter.isSkippedFreediveSession($1) ? 1 : 0) }
    }

    /// 이 형식으로 실제로 파일에 들어가는 로그 수(프리다이빙 세션은 1개로 센다). UDDF만 세션을 뺀다.
    func exportedCount(for format: DiveLogExportFormat) -> Int {
        format == .uddf ? totalCount - uddfSkippedSessionCount : totalCount
    }

    static func select(logs: [DiveLog],
                       imported: [ImportedDiveLog],
                       scope: DiveLogExportScope,
                       includeImported: Bool,
                       calendar: Calendar = .current) -> DiveLogExportSelection {
        switch scope {
        case .all:
            return DiveLogExportSelection(logs: logs.sorted { $0.date < $1.date },
                                          imported: includeImported ? imported.sorted { $0.date < $1.date } : [])
        case .single(let id):
            return DiveLogExportSelection(logs: logs.filter { $0.id == id },
                                          imported: includeImported ? imported.filter { $0.id == id } : [])
        case .dateRange(let from, let to):
            // 2.2 (lane timezone): 고른 날짜(이 기기 달력)와 **다이브의 현지 날짜**를 비교한다 — 로그북 행에 '9월 5일'로 찍힌
            //   다이브가 9월 5일 범위에서 빠지지 않게. 시간대를 모르는 다이브는 `calendar`의 시간대(종전과 같다).
            func dayKey(_ date: Date, _ zone: TimeZone) -> Int {
                var cal = calendar
                cal.timeZone = zone
                let c = cal.dateComponents([.year, .month, .day], from: date)
                return (c.year ?? 0) * 10_000 + (c.month ?? 0) * 100 + (c.day ?? 0)
            }
            let lo = dayKey(min(from, to), calendar.timeZone)
            let hi = dayKey(max(from, to), calendar.timeZone)
            let inRange: (Date, TimeZone) -> Bool = { date, zone in
                let k = dayKey(date, zone)
                return k >= lo && k <= hi
            }
            // 가져온 다이브는 원본 오프셋 → 파일 벽시계 → 달력(리뷰 #2 — 파일에 10일로 적힌 다이브는 10일).
            return DiveLogExportSelection(
                logs: logs.filter { inRange($0.date, DiveLocalTime.displayZone($0.timeZoneStamp, fallback: calendar.timeZone)) }
                    .sorted { $0.date < $1.date },
                imported: includeImported
                    ? imported.filter { inRange($0.date, $0.displayZone(fallback: calendar.timeZone)) }.sorted { $0.date < $1.date }
                    : [])
        }
    }
}

// MARK: - Shared formatting

nonisolated enum DiveLogExportFormatting {
    /// 포매터 캐시 — 행·다이브마다 새로 만들면 수천 개 내보내기에서 초 단위가 걸린다. 시간대·형식별로 한 번만 만든다.
    ///   메인 밖(Task.detached)에서 불리므로 잠금으로 보호한다. 두 포매터 모두 만든 뒤 설정을 바꾸지 않으면 스레드 안전하다.
    nonisolated private final class FormatterCache: @unchecked Sendable {
        private let lock = NSLock()
        private var iso: [String: ISO8601DateFormatter] = [:]
        private var plain: [String: DateFormatter] = [:]

        func iso(_ timeZone: TimeZone) -> ISO8601DateFormatter {
            lock.lock(); defer { lock.unlock() }
            if let f = iso[timeZone.identifier] { return f }
            let f = ISO8601DateFormatter()
            f.timeZone = timeZone
            f.formatOptions = [.withInternetDateTime]
            iso[timeZone.identifier] = f
            return f
        }

        func plain(_ format: String, _ timeZone: TimeZone) -> DateFormatter {
            let key = format + "|" + timeZone.identifier
            lock.lock(); defer { lock.unlock() }
            if let f = plain[key] { return f }
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = timeZone
            f.dateFormat = format
            plain[key] = f
            return f
        }
    }

    private static let cache = FormatterCache()

    /// ISO 8601, 초 단위, 오프셋 포함 — 예: 2026-09-26T10:30:00+09:00. (Subsurface는 오프셋을 무시하고 벽시계만 읽는다.)
    static func isoDateTime(_ date: Date, timeZone: TimeZone) -> String {
        var s = cache.iso(timeZone).string(from: date)
        // ISO8601DateFormatter는 UTC를 'Z'로 쓴다 — 열 형식을 한 가지로(+00:00) 맞춘다.
        if s.hasSuffix("Z") { s = String(s.dropLast()) + "+00:00" }
        return s
    }

    /// 2.2 (lane timezone 리뷰 #2): 오프셋 없는 ISO 8601 벽시계 — 예: 2025-03-10T10:30:00. 시간대를 모르고 벽시계만 아는
    ///   가져온 다이브용(원본 파일과 같은 형식). `timeZone`은 그 벽시계를 그리는 시계다(ImportedDiveLog.wallClockZone).
    static func isoLocalDateTime(_ date: Date, timeZone: TimeZone) -> String {
        cache.plain("yyyy-MM-dd'T'HH:mm:ss", timeZone).string(from: date)
    }

    /// "+09:00" / "-03:30".
    static func utcOffset(_ date: Date, timeZone: TimeZone) -> String {
        let seconds = timeZone.secondsFromGMT(for: date)
        let sign = seconds < 0 ? "-" : "+"
        let a = abs(seconds)
        return String(format: "%@%02d:%02d", sign, a / 3600, (a % 3600) / 60)
    }

    /// 기계가 읽는 숫자 — 로케일과 무관하게 마침표 소수점(쉼표 로케일에서도 CSV 열이 깨지지 않게).
    static func number(_ value: Double, digits: Int) -> String {
        String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    /// v2.2 (io): 소수 `digits`자리 **내림** — CNS·OTU(워치 계기·로그 상세의 정수 내림과 같은 방향, 79.96 %가 '80.0'이 되지 않게).
    ///   부동소수 표현 오차(0.3 × 10 = 2.9999…)가 한 자리를 깎지 않도록 아주 작은 여유를 둔다.
    static func flooredNumber(_ value: Double, digits: Int) -> String {
        let scale = pow(10, Double(digits))
        return number(((max(0, value) * scale) + 1e-9).rounded(.down) / scale, digits: digits)
    }

    static func fileDateStamp(_ date: Date, timeZone: TimeZone = .current) -> String {
        cache.plain("yyyy-MM-dd", timeZone).string(from: date)
    }

    static func fileTimeStamp(_ date: Date, timeZone: TimeZone = .current) -> String {
        cache.plain("yyyy-MM-dd-HHmm", timeZone).string(from: date)
    }

    /// 프리다이빙 로그에서 수심이 이 로그의 값인가 — LogHeadline.usesDepth(로그 상세·공유 카드)와 같은 규칙.
    ///   태그 우선(CWT/CWTB/FIM은 수심, STA/DYN/DNF는 아님), 태그 없는 구 로그는 수심 유무.
    static func freediveUsesDepth(_ log: DiveLog) -> Bool {
        guard (log.diveMode ?? .scuba) == .freedive else { return true }
        let tag = log.freediveDiscipline ?? ""
        if tag == "STA" || tag == "DYN" || tag == "DNF" { return false }
        if ["CWT", "CWTB", "FIM"].contains(tag) { return true }
        return log.maxDepth > 0.05
    }

    /// 산소 비율(%) — 공기는 21. TankConfig가 공기의 O₂를 21로 정규화한다.
    static func oxygenPercent(_ tank: TankConfig) -> Int {
        tank.tankType == .air ? 21 : tank.oxygenPercent
    }

    static func gasName(oxygenPercent: Int, heliumPercent: Int = 0) -> String {
        if heliumPercent > 0 { return "Tx \(oxygenPercent)/\(heliumPercent)" }
        return oxygenPercent == 21 ? "Air" : "EAN\(oxygenPercent)"
    }
}

// MARK: - CSV

/// 다이브당 한 줄 CSV. 헤더는 영어 고정(스프레드시트·다른 로그북이 열 이름으로 매핑한다), 숫자는 마침표 소수점,
/// 줄 끝은 CRLF(RFC 4180), 파일 앞에 UTF-8 BOM(Excel이 한글·일본어 메모를 깨뜨리지 않게).
nonisolated enum DiveLogCSVExporter {
    static let columns: [String] = [
        "source", "source_name", "dive_id",
        "date_time", "utc_offset", "duration_s",
        "dive_mode", "discipline",
        "max_depth", "avg_depth", "depth_unit",
        "water_temp_min", "water_temp_avg", "water_temp_max", "temperature_unit",
        "gas", "o2_percent", "he_percent", "tank_volume_l",
        "start_pressure", "end_pressure", "pressure_unit", "pressure_source",
        "sac_l_min", "sac_source",
        "gf_low", "gf_high", "deco_required", "no_fly_until",
        "cns_end_percent", "otu", "o2_exposure_source",   // v2.2 (io): 산소 노출 — 모르면 빈 칸(머리말)
        "cns_model_range_exceeded",                        // 2.2 통합 w1: ppO₂ > 1.6 bar — cns_end_percent는 하한(머리말)
        "location", "entry_lat", "entry_lon", "exit_lat", "exit_lon",
        "buddy", "notes",
        "freedive_dives", "freedive_longest_s", "freedive_distance_m", "freedive_surface_rest_s",
        "profile_samples",
    ]

    static let byteOrderMark = "\u{FEFF}"
    static let lineEnding = "\r\n"

    static func document(logs: [DiveLog], imported: [ImportedDiveLog], timeZone: TimeZone = .current) -> String {
        var lines = [columns.map { escape($0) }.joined(separator: ",")]
        // 이 앱의 로그와 가져온 다이브를 날짜순으로 한 표에 — 출처는 source 열이 말한다.
        var rows: [(Date, [String])] = logs.map { ($0.date, row(for: $0, timeZone: timeZone)) }
        rows += imported.map { ($0.date, row(for: $0, timeZone: timeZone)) }
        rows.sort { $0.0 < $1.0 }
        lines += rows.map { $0.1.map { escape($0) }.joined(separator: ",") }
        return byteOrderMark + lines.joined(separator: lineEnding) + lineEnding
    }

    /// RFC 4180 — 쉼표·따옴표·줄바꿈·앞뒤 공백이 있으면 따옴표로 감싸고 안의 따옴표는 두 번.
    static func escape(_ field: String) -> String {
        let needsQuotes = field.contains(",") || field.contains("\"") || field.contains("\n") || field.contains("\r")
            || field.hasPrefix(" ") || field.hasSuffix(" ")
        guard needsQuotes else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// 자유 입력 텍스트(메모·버디·장소) — 스프레드시트 수식 주입 방지. =, +, -, @, 탭, CR로 시작하면 작은따옴표를 앞에 붙인다.
    ///   숫자 열에는 쓰지 않는다(음수 경도 "-122.4"가 텍스트가 된다).
    static func text(_ value: String?) -> String {
        guard let value, !value.isEmpty else { return "" }
        if let first = value.unicodeScalars.first, "=+-@\t\r".unicodeScalars.contains(first) {
            return "'" + value
        }
        return value
    }

    private static func num(_ v: Double?, _ digits: Int) -> String {
        guard let v, v.isFinite else { return "" }
        return DiveLogExportFormatting.number(v, digits: digits)
    }

    private static func coord(_ v: Double?) -> String { num(v, 6) }

    static func row(for log: DiveLog, timeZone: TimeZone) -> [String] {
        let isFreedive = (log.diveMode ?? .scuba) == .freedive
        let subs = log.freediveSubDives ?? []
        let userEntered = log.pressureUserEntered == true
        let endKnown = DiveLogGasDisplay.endBarIsKnown(endBar: log.endBar, userEntered: userEntered)
        let sacKnown = log.avgSAC > DiveLogGasDisplay.unknownSACCeiling
        let o2 = DiveLogExportFormatting.oxygenPercent(log.tankConfig)
        let usesDepth = DiveLogExportFormatting.freediveUsesDepth(log)

        var values: [String: String] = [:]
        values["source"] = "divecore"
        values["source_name"] = "DiveCore"
        values["dive_id"] = log.id.uuidString
        // 2.2 (lane timezone): 다이브 현지 시각 + 그 오프셋(모르면 문서 시간대).
        let diveZone = DiveLocalTime.displayZone(log.timeZoneStamp, fallback: timeZone)
        values["date_time"] = DiveLogExportFormatting.isoDateTime(log.date, timeZone: diveZone)
        values["utc_offset"] = DiveLogExportFormatting.utcOffset(log.date, timeZone: diveZone)
        values["duration_s"] = String(Int(log.duration.rounded()))
        values["dive_mode"] = isFreedive ? "freedive" : "scuba"
        values["discipline"] = isFreedive ? (log.freediveDiscipline ?? "") : ""
        values["max_depth"] = (usesDepth && log.maxDepth > 0.05) ? num(log.maxDepth, 2) : ""
        // 프리다이빙 세션은 평균 수심을 기록하지 않는다(0을 적는다) — 빈 칸. 스쿠버의 0도 '모름'(구 로그).
        values["avg_depth"] = (!isFreedive && log.avgDepth > 0.05) ? num(log.avgDepth, 2) : ""
        values["depth_unit"] = "m"
        values["water_temp_min"] = num(log.waterTempMin, 1)
        values["water_temp_avg"] = num(log.waterTempAvg, 1)
        values["water_temp_max"] = num(log.waterTempMax, 1)
        values["temperature_unit"] = "C"
        if !isFreedive {
            values["gas"] = DiveLogExportFormatting.gasName(oxygenPercent: o2)
            values["o2_percent"] = String(o2)
            values["he_percent"] = "0"
            values["tank_volume_l"] = num(log.tankConfig.volumeLiters, 1)
            values["start_pressure"] = log.startBar > 1 ? num(log.startBar, 0) : ""
            values["end_pressure"] = endKnown ? num(log.endBar, 0) : ""
            values["pressure_unit"] = "bar"
            let anyPressure = log.startBar > 1 || endKnown
            values["pressure_source"] = anyPressure ? (userEntered ? "diver_entered" : "estimated") : ""
            values["sac_l_min"] = sacKnown ? num(log.avgSAC, 1) : ""
            // 출처 어휘는 pressure_source와 같다(diver_entered / estimated) — 사용자 스프레드시트가 이 값에 기댄다.
            values["sac_source"] = sacKnown ? (userEntered ? "diver_entered" : "estimated") : ""
            values["gf_low"] = log.gfLow.map(String.init) ?? ""
            values["gf_high"] = log.gfHigh.map(String.init) ?? ""
            values["deco_required"] = log.decoRequired.map { $0 ? "yes" : "no" } ?? ""
            // v2.2 (io, 오너 결정 §3): 산소 노출 — 로그 상세와 같은 판정. 기록도 프로파일도 없으면 빈 칸.
            if let o2 = LogOxygenExposure.resolve(log) {
                values["cns_end_percent"] = DiveLogExportFormatting.flooredNumber(o2.cnsPercent, digits: 1)
                values["otu"] = DiveLogExportFormatting.flooredNumber(o2.otu, digits: 1)
                values["o2_exposure_source"] = o2.source == .recorded ? "recorded" : "calculated"
                // 2.2 통합 w1: 모델 범위 초과 — CNS는 1.6 bar 줄의 속도로만 센 하한이다(로그 상세 각주와 같은 판정). 어휘는 deco_required와 같다.
                values["cns_model_range_exceeded"] = o2.modelRangeExceeded ? "yes" : "no"
            }
            values["profile_samples"] = String(log.routeSamples?.count ?? 0)
        } else {
            values["freedive_dives"] = String(subs.count)
            values["freedive_longest_s"] = subs.map(\.duration).max().map { String(Int($0.rounded())) } ?? ""
            let distances = subs.compactMap(\.distance).filter { $0 > 0 }
            values["freedive_distance_m"] = distances.isEmpty ? "" : num(distances.reduce(0, +), 1)
            values["freedive_surface_rest_s"] = log.freediveSurfaceRestTime.map { String(Int($0.rounded())) } ?? ""
            values["profile_samples"] = String(subs.reduce(0) { $0 + ($1.depthSamples?.count ?? 0) })
        }
        values["no_fly_until"] = log.noFlyUntil.map { DiveLogExportFormatting.isoDateTime($0, timeZone: timeZone) } ?? ""
        values["location"] = text(log.location)
        values["entry_lat"] = coord(log.entryPoint?.latitude)
        values["entry_lon"] = coord(log.entryPoint?.longitude)
        values["exit_lat"] = coord(log.exitPoint?.latitude)
        values["exit_lon"] = coord(log.exitPoint?.longitude)
        values["buddy"] = text(log.buddy)
        values["notes"] = text(log.note)
        return columns.map { values[$0] ?? "" }
    }

    static func row(for dive: ImportedDiveLog, timeZone: TimeZone) -> [String] {
        var values: [String: String] = [:]
        values["source"] = ImportedDiveLog.sourceKind   // v2.2 (io): CloudKit `source`와 같은 어휘
        let name = [dive.sourceName, dive.sourceComputer ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        values["source_name"] = text(name.isEmpty ? dive.sourceFileName : name)
        values["dive_id"] = text(dive.sourceDiveID ?? dive.id.uuidString)
        // 2.2 (lane timezone): 원본 오프셋이 있으면 그 현지 시각(가져온 파일과 같은 벽시계) + 오프셋. 오프셋 없는 파일은
        //   원본의 벽시계를 오프셋 없이(utc_offset 빈칸 — 리뷰 #2, 모르는 값을 지어내지 않는다). 둘 다 없는 옛 기록만 문서 시간대.
        let diveZone = dive.displayZone(fallback: timeZone)
        if dive.exportsFloatingWallClock {
            values["date_time"] = DiveLogExportFormatting.isoLocalDateTime(dive.date, timeZone: diveZone)
            values["utc_offset"] = ""
        } else {
            values["date_time"] = DiveLogExportFormatting.isoDateTime(dive.date, timeZone: diveZone)
            values["utc_offset"] = DiveLogExportFormatting.utcOffset(dive.date, timeZone: diveZone)
        }
        values["duration_s"] = String(Int(dive.duration.rounded()))
        values["max_depth"] = num(dive.maxDepth, 2)
        values["avg_depth"] = num(dive.avgDepth, 2)
        values["depth_unit"] = "m"
        values["water_temp_min"] = num(dive.waterTempMin, 1)
        values["water_temp_avg"] = num(dive.waterTempAvg, 1)
        values["water_temp_max"] = num(dive.waterTempMax, 1)
        values["temperature_unit"] = "C"
        values["gas"] = dive.gasLabel ?? ""
        values["o2_percent"] = num(dive.oxygenPercent, 0)
        values["he_percent"] = num(dive.heliumPercent, 0)
        values["tank_volume_l"] = num(dive.tankVolumeLiters, 1)
        values["start_pressure"] = num(dive.startBar, 0)
        values["end_pressure"] = num(dive.endBar, 0)
        values["pressure_unit"] = "bar"
        values["pressure_source"] = (dive.startBar != nil || dive.endBar != nil) ? "imported" : ""
        values["location"] = text(dive.siteName)
        values["entry_lat"] = coord(dive.latitude)
        values["entry_lon"] = coord(dive.longitude)
        values["buddy"] = text(dive.buddy)
        values["notes"] = text(dive.notes)
        values["profile_samples"] = String(dive.samples.count)
        return columns.map { values[$0] ?? "" }
    }
}

// MARK: - UDDF 3.2

/// UDDF 3.2 문서 — Subsurface가 읽는 구조(generator · diver · divesite · gasdefinitions · profiledata/repetitiongroup/dive).
/// 단위는 규격대로 SI: 수심 m, 시간 s, 온도 K, 압력 Pa, 탱크 부피 m³, 기체 비율 0–1.
nonisolated enum UDDFWriter {
    static let namespace = "http://www.streit.cc/uddf/3.2/"
    static let version = "3.2.0"

    struct Result {
        var xml: String
        /// UDDF에 싣지 못한 프리다이빙 세션 수(STA/DYN/DNF, 또는 시각·프로파일이 없는 구 로그) — CSV·JSON에는 있다.
        var skippedFreediveSessions: Int
        var diveCount: Int
    }

    struct Site: Hashable { var name: String; var latitude: Double?; var longitude: Double? }
    struct Mix: Hashable { var o2: Int; var he: Int }
    struct Sample { var t: Double; var depth: Double; var temperatureC: Double?; var pressureBar: Double? }

    /// 한 다이브(스쿠버 로그, 프리다이빙 서브 잠수, 가져온 다이브)의 중립 표현.
    struct Dive {
        var id: String
        var group: String
        var start: Date
        var duration: Double
        var maxDepth: Double
        var avgDepth: Double?
        var lowestTempC: Double?
        var mix: Mix?
        var isOpenCircuitScuba: Bool
        var tankVolumeL: Double?
        var pressureBeginBar: Double?
        var pressureEndBar: Double?
        var site: Site?
        var buddy: String?
        var notes: String
        var noFlightSeconds: Double?
        var samples: [Sample]
        /// 2.2 (lane timezone): 이 다이브의 현지 시간대 — datetime을 이 시계로 적는다. nil = 모름(문서 시간대).
        var timeZone: TimeZone? = nil
        /// 2.2 (lane timezone 리뷰 #2): datetime을 오프셋 없이 적는다 — 시간대를 모르고 파일의 벽시계만 아는 가져온 다이브.
        var floatingWallClock: Bool = false
        /// v2.2 (io): 다이브 종료 시점의 CNS %·이번 다이브 OTU — 워치 기록값만(머리말). 마지막 waypoint의 `<cns>`·`<otu>`.
        ///   2.2 통합 w1: 모델 범위를 넘은(ppO₂ > 1.6 bar) 기록값의 CNS는 하한이라 nil이다(OTU는 그대로 — 머리말).
        var endCNSPercent: Double? = nil
        var endOTU: Double? = nil
    }

    static func document(logs: [DiveLog],
                         imported: [ImportedDiveLog],
                         generatorVersion: String,
                         exportedAt: Date = Date(),
                         timeZone: TimeZone = .current) -> Result {
        var dives: [Dive] = []
        var skipped = 0
        for log in logs {
            if isSkippedFreediveSession(log) {
                skipped += 1
            } else if (log.diveMode ?? .scuba) == .freedive {
                dives += freediveDives(log)
            } else {
                dives.append(scubaDive(log, timeZone: timeZone))
            }
        }
        dives += imported.map { importedDive($0, timeZone: timeZone) }
        dives.sort { $0.start < $1.start }
        let xml = render(dives: dives, generatorVersion: generatorVersion, exportedAt: exportedAt, timeZone: timeZone)
        return Result(xml: xml, skippedFreediveSessions: skipped, diveCount: dives.count)
    }

    // MARK: DiveLog → Dive

    static func scubaDive(_ log: DiveLog, timeZone: TimeZone) -> Dive {
        let userEntered = log.pressureUserEntered == true
        // 트랜스미터 없음 — 추정 압력은 싣지 않는다(UDDF에는 '추정' 표시가 없다). 다이버가 SPG에서 적은 값만.
        let begin: Double? = (userEntered && log.startBar > 1) ? log.startBar : nil
        let end: Double? = userEntered ? log.endBar : nil
        let samples = (log.routeSamples ?? [])
            .sorted { $0.t < $1.t }
            .reduce(into: [Sample]()) { acc, s in
                // 같은 t가 반복되면 마지막 값(샘플은 t로 배치 — 인덱스가 아니다).
                if let last = acc.last, last.t == Double(s.t) { acc.removeLast() }
                acc.append(Sample(t: Double(s.t), depth: max(0, s.depth), temperatureC: nil, pressureBar: nil))
            }
        let endOfDive = log.date.addingTimeInterval(log.duration)
        let noFlight = log.noFlyUntil.map { max(0, $0.timeIntervalSince(endOfDive)) }
        let diveZone = DiveLocalTime.displayZone(log.timeZoneStamp, fallback: timeZone)   // 2.2 (lane timezone)
        // v2.2 (io): 워치가 다이브 중 적산한 값만 — 폰의 계산값(잔류 없음)은 UDDF에 싣지 않는다(머리말).
        let recordedO2 = LogOxygenExposure.resolve(log).flatMap { $0.source == .recorded ? $0 : nil }
        return Dive(
            id: "dive_\(log.id.uuidString)",
            group: "rg_day_\(DiveLogExportFormatting.fileDateStamp(log.date, timeZone: diveZone))",
            start: log.date,
            duration: log.duration,
            maxDepth: log.maxDepth,
            avgDepth: log.avgDepth > 0.05 ? log.avgDepth : nil,
            lowestTempC: log.waterTempMin,
            mix: Mix(o2: DiveLogExportFormatting.oxygenPercent(log.tankConfig), he: 0),
            isOpenCircuitScuba: true,
            tankVolumeL: log.tankConfig.volumeLiters > 0 ? log.tankConfig.volumeLiters : nil,
            pressureBeginBar: begin,
            pressureEndBar: end,
            site: site(name: log.location, coordinate: log.entryPoint),
            buddy: log.buddy.isEmpty ? nil : log.buddy,
            notes: log.note,
            noFlightSeconds: noFlight,
            samples: samples,
            timeZone: diveZone,
            // 2.2 통합 w1: 모델 범위 초과 기록값의 CNS는 하한 — UDDF에는 하한 표시가 없어 싣지 않는다(머리말, CSV는 표시 열과 함께 싣는다).
            endCNSPercent: (recordedO2?.modelRangeExceeded ?? false) ? nil : recordedO2?.cnsPercent,
            endOTU: recordedO2?.otu)
    }

    /// UDDF에 실을 수 없는 프리다이빙 세션인가 — STA/DYN/DNF(수심 종목 아님), 또는 실을 서브 잠수가 하나도 없는 세션
    /// (시작 시각·1 Hz 수심 샘플이 없는 구 로그). `document`와 화면(`DiveLogExportSelection.uddfSkippedSessionCount`)의
    /// **단일 판정** — 둘이 따로 세면 화면의 개수와 파일 내용이 어긋난다. 샘플 배열을 만들지 않는 가벼운 검사다.
    static func isSkippedFreediveSession(_ log: DiveLog) -> Bool {
        guard (log.diveMode ?? .scuba) == .freedive else { return false }
        guard DiveLogExportFormatting.freediveUsesDepth(log) else { return true }
        return !(log.freediveSubDives ?? []).contains(where: isExportableSubDive)
    }

    private static func isExportableSubDive(_ sub: FreediveSubDive) -> Bool {
        sub.startedAt != nil && (sub.depthSamples?.count ?? 0) >= 2 && sub.duration > 0
    }

    /// 수심 종목 프리다이빙 세션의 서브 잠수 — 실제 시작 시각과 1 Hz 수심 샘플이 있는 것만(합산 추정 금지).
    static func freediveDives(_ log: DiveLog) -> [Dive] {
        guard DiveLogExportFormatting.freediveUsesDepth(log) else { return [] }
        let subs = log.freediveSubDives ?? []
        var out: [Dive] = []
        for sub in subs {
            guard isExportableSubDive(sub), let started = sub.startedAt, let samples = sub.depthSamples else { continue }
            out.append(Dive(
                id: "dive_\(sub.id.uuidString)",
                group: "rg_session_\(log.id.uuidString)",
                start: started,
                duration: sub.duration,
                maxDepth: sub.maxDepth,
                avgDepth: nil,
                lowestTempC: nil,
                mix: nil,
                isOpenCircuitScuba: false,
                tankVolumeL: nil,
                pressureBeginBar: nil,
                pressureEndBar: nil,
                site: site(name: log.location, coordinate: log.entryPoint),
                buddy: log.buddy.isEmpty ? nil : log.buddy,
                notes: out.isEmpty ? log.note : "",
                noFlightSeconds: nil,
                samples: freediveWaypoints(samples: samples, heldIndices: sub.heldSampleIndices),
                timeZone: log.timeZoneStamp.timeZone))   // 2.2 (lane timezone): 세션의 현지 시간대
        }
        return out
    }

    // 서브 잠수의 waypoint — 샘플 index가 잠수 시작 후 초다. 새 측정 없이 반복된 초(heldIndices)는 측정이 아니므로 싣지 않는다.
    // 반복이 끝난 직후도 측정이 아니다: 새 측정이 도착해도 워치 화면은 그 값을 필터를 지나서야 보여 주므로, 반복 직후의 표시 없는 샘플은
    // 옛 값 그대로(직전 반복값과 같은 값)이거나 중간 값이다. 같은 값은 모두, 그 뒤 표시 없는 샘플 하나(중간 값일 수 있다)를 싣지 않는다.
    // 남은 waypoint의 시각은 그대로다(반복을 뺀다고 뒤 샘플을 당기지 않는다).
    static func freediveWaypoints(samples: [Double], heldIndices: [Int]?) -> [Sample] {
        let held = Set(heldIndices ?? [])
        var lastHeldDepth: Double? = nil
        var out: [Sample] = []
        for (offset, depth) in samples.enumerated() {
            if held.contains(offset) {
                lastHeldDepth = depth
                continue
            }
            if let carried = lastHeldDepth {
                if depth != carried { lastHeldDepth = nil }   // 중간 값일 수 있는 첫 샘플 하나는 싣지 않고 끝낸다
                continue
            }
            out.append(Sample(t: Double(offset), depth: max(0, depth), temperatureC: nil, pressureBar: nil))
        }
        return out
    }

    static func importedDive(_ dive: ImportedDiveLog, timeZone: TimeZone) -> Dive {
        Dive(
            id: "dive_\(dive.id.uuidString)",
            group: "rg_day_\(DiveLogExportFormatting.fileDateStamp(dive.date, timeZone: dive.displayZone(fallback: timeZone)))",
            start: dive.date,
            duration: dive.duration,
            maxDepth: dive.maxDepth,
            avgDepth: dive.avgDepth,
            lowestTempC: dive.waterTempMin,
            mix: dive.oxygenPercent.map { Mix(o2: Int($0.rounded()), he: Int((dive.heliumPercent ?? 0).rounded())) },
            isOpenCircuitScuba: dive.oxygenPercent != nil || dive.startBar != nil,
            tankVolumeL: dive.tankVolumeLiters,
            pressureBeginBar: dive.startBar,
            pressureEndBar: dive.endBar,
            site: dive.hasLocation || dive.latitude != nil
                ? Site(name: dive.siteName ?? "", latitude: dive.latitude, longitude: dive.longitude) : nil,
            buddy: dive.buddy.isEmpty ? nil : dive.buddy,
            notes: dive.notes,
            noFlightSeconds: nil,
            samples: dive.samples.map { Sample(t: $0.t, depth: $0.depth, temperatureC: $0.temperature, pressureBar: $0.pressure) },
            // 2.2 (lane timezone): 원본 오프셋 → 파일 벽시계(오프셋 없이 적는다, 리뷰 #2) → nil(문서 시간대).
            timeZone: dive.timeZoneStamp.timeZone ?? dive.wallClockZone,
            floatingWallClock: dive.exportsFloatingWallClock)
    }

    private static func site(name: String?, coordinate: DiveCoordinate?) -> Site? {
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || coordinate != nil else { return nil }
        return Site(name: trimmed, latitude: coordinate?.latitude, longitude: coordinate?.longitude)
    }

    // MARK: Rendering

    static func escapeXML(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for scalar in s.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            default:
                // XML 1.0이 허용하지 않는 제어 문자는 버린다(탭·줄바꿈·CR만 허용).
                if scalar.value < 0x20 && scalar != "\t" && scalar != "\n" && scalar != "\r" { continue }
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    private static func n(_ v: Double, _ d: Int) -> String { DiveLogExportFormatting.number(v, digits: d) }
    private static func kelvin(_ c: Double) -> String { n(c + 273.15, 2) }
    private static func pascal(_ bar: Double) -> String { n(bar * 100_000, 0) }

    static func mixID(_ m: Mix) -> String { m.he > 0 ? "mix_tx\(m.o2)_\(m.he)" : (m.o2 == 21 ? "mix_air" : "mix_ean\(m.o2)") }

    static func render(dives: [Dive], generatorVersion: String, exportedAt: Date, timeZone: TimeZone) -> String {
        // 정의 목록(장소·버디·기체)은 중복 없이 한 번씩, 다이브는 link ref로 가리킨다.
        var siteIDs: [Site: String] = [:]
        var siteOrder: [Site] = []
        var buddyIDs: [String: String] = [:]
        var buddyOrder: [String] = []
        var mixOrder: [Mix] = []
        for d in dives {
            if let s = d.site, siteIDs[s] == nil { siteIDs[s] = "site_\(siteOrder.count + 1)"; siteOrder.append(s) }
            if let b = d.buddy, buddyIDs[b] == nil { buddyIDs[b] = "buddy_\(buddyOrder.count + 1)"; buddyOrder.append(b) }
            if let m = d.mix, !mixOrder.contains(m) { mixOrder.append(m) }
        }

        var x = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        x += "<uddf xmlns=\"\(namespace)\" version=\"\(version)\">\n"
        x += "  <generator>\n"
        x += "    <name>DiveCore</name>\n"
        x += "    <type>divecomputer</type>\n"
        x += "    <manufacturer id=\"divecore\">\n      <name>DiveCore</name>\n    </manufacturer>\n"
        x += "    <version>\(escapeXML(generatorVersion))</version>\n"
        x += "    <datetime>\(DiveLogExportFormatting.isoDateTime(exportedAt, timeZone: timeZone))</datetime>\n"
        x += "  </generator>\n"

        x += "  <diver>\n"
        x += "    <owner id=\"owner\">\n"
        x += "      <equipment>\n"
        x += "        <divecomputer id=\"dc_watch\">\n          <name>Apple Watch Ultra</name>\n          <model>DiveCore</model>\n        </divecomputer>\n"
        x += "      </equipment>\n"
        x += "    </owner>\n"
        for b in buddyOrder {
            x += "    <buddy id=\"\(buddyIDs[b]!)\">\n"
            x += "      <personal>\n        <firstname>\(escapeXML(b))</firstname>\n      </personal>\n"
            x += "    </buddy>\n"
        }
        x += "  </diver>\n"

        if !siteOrder.isEmpty {
            x += "  <divesite>\n"
            for s in siteOrder {
                x += "    <site id=\"\(siteIDs[s]!)\">\n"
                x += "      <name>\(escapeXML(s.name))</name>\n"
                if s.latitude != nil || s.longitude != nil || !s.name.isEmpty {
                    x += "      <geography>\n"
                    if !s.name.isEmpty { x += "        <location>\(escapeXML(s.name))</location>\n" }
                    if let lat = s.latitude { x += "        <latitude>\(n(lat, 6))</latitude>\n" }
                    if let lon = s.longitude { x += "        <longitude>\(n(lon, 6))</longitude>\n" }
                    x += "      </geography>\n"
                }
                x += "    </site>\n"
            }
            x += "  </divesite>\n"
        }

        if !mixOrder.isEmpty {
            x += "  <gasdefinitions>\n"
            for m in mixOrder {
                let o2 = Double(m.o2) / 100
                let he = Double(m.he) / 100
                x += "    <mix id=\"\(mixID(m))\">\n"
                x += "      <name>\(DiveLogExportFormatting.gasName(oxygenPercent: m.o2, heliumPercent: m.he))</name>\n"
                x += "      <o2>\(n(o2, 3))</o2>\n"
                x += "      <n2>\(n(max(0, 1 - o2 - he), 3))</n2>\n"
                x += "      <he>\(n(he, 3))</he>\n"
                x += "    </mix>\n"
            }
            x += "  </gasdefinitions>\n"
        }

        x += "  <profiledata>\n"
        var currentGroup: String?
        for d in dives {
            if d.group != currentGroup {
                if currentGroup != nil { x += "    </repetitiongroup>\n" }
                x += "    <repetitiongroup id=\"\(escapeXML(d.group))_\(d.id.suffix(8))\">\n"
                currentGroup = d.group
            }
            x += "      <dive id=\"\(escapeXML(d.id))\">\n"
            x += "        <informationbeforedive>\n"
            if let s = d.site, let sid = siteIDs[s] { x += "          <link ref=\"\(sid)\"/>\n" }
            if let b = d.buddy, let bid = buddyIDs[b] { x += "          <link ref=\"\(bid)\"/>\n" }
            let startText = d.floatingWallClock
                ? DiveLogExportFormatting.isoLocalDateTime(d.start, timeZone: d.timeZone ?? timeZone)
                : DiveLogExportFormatting.isoDateTime(d.start, timeZone: d.timeZone ?? timeZone)
            x += "          <datetime>\(startText)</datetime>\n"
            if d.isOpenCircuitScuba { x += "          <apparatus>open-scuba</apparatus>\n" }
            x += "        </informationbeforedive>\n"
            if let m = d.mix {
                x += "        <tankdata>\n"
                x += "          <link ref=\"\(mixID(m))\"/>\n"
                if let v = d.tankVolumeL { x += "          <tankvolume>\(n(v / 1000, 4))</tankvolume>\n" }
                if let b = d.pressureBeginBar { x += "          <tankpressurebegin>\(pascal(b))</tankpressurebegin>\n" }
                if let e = d.pressureEndBar { x += "          <tankpressureend>\(pascal(e))</tankpressureend>\n" }
                x += "        </tankdata>\n"
            }
            if !d.samples.isEmpty {
                x += "        <samples>\n"
                let lastIndex = d.samples.count - 1
                for (i, s) in d.samples.enumerated() {
                    // UDDF waypoint 자식은 이름순(cns · depth · divetime · otu · switchmix · tankpressure · temperature).
                    x += "          <waypoint>"
                    // v2.2 (io): 종료 CNS(%)·OTU는 그 값이 성립하는 마지막 waypoint에만 — 표준 요소, 워치 기록값만.
                    if i == lastIndex, let cns = d.endCNSPercent {
                        x += "<cns>\(DiveLogExportFormatting.flooredNumber(cns, digits: 1))</cns>"
                    }
                    x += "<depth>\(n(s.depth, 2))</depth>"
                    x += "<divetime>\(n(s.t, s.t.rounded() == s.t ? 0 : 1))</divetime>"
                    if i == lastIndex, let otu = d.endOTU {
                        x += "<otu>\(DiveLogExportFormatting.flooredNumber(otu, digits: 1))</otu>"
                    }
                    if i == 0, let m = d.mix { x += "<switchmix ref=\"\(mixID(m))\"/>" }
                    if let p = s.pressureBar { x += "<tankpressure>\(pascal(p))</tankpressure>" }
                    if let c = s.temperatureC { x += "<temperature>\(kelvin(c))</temperature>" }
                    x += "</waypoint>\n"
                }
                x += "        </samples>\n"
            }
            x += "        <informationafterdive>\n"
            // 이름순(averagedepth · diveduration · greatestdepth · lowesttemperature · noflighttime · notes).
            if let avg = d.avgDepth { x += "          <averagedepth>\(n(avg, 2))</averagedepth>\n" }
            x += "          <diveduration>\(n(d.duration.rounded(), 0))</diveduration>\n"
            x += "          <greatestdepth>\(n(d.maxDepth, 2))</greatestdepth>\n"
            if let t = d.lowestTempC { x += "          <lowesttemperature>\(kelvin(t))</lowesttemperature>\n" }
            if let nf = d.noFlightSeconds { x += "          <noflighttime>\(n(nf.rounded(), 0))</noflighttime>\n" }
            let paras = d.notes.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            if !paras.isEmpty {
                x += "          <notes>\n"
                for p in paras { x += "            <para>\(escapeXML(p))</para>\n" }
                x += "          </notes>\n"
            }
            x += "        </informationafterdive>\n"
            x += "      </dive>\n"
        }
        if currentGroup != nil { x += "    </repetitiongroup>\n" }
        x += "  </profiledata>\n"
        x += "</uddf>\n"
        return x
    }
}

// MARK: - JSON backup

/// 이 앱 자신의 로그를 **무손실**로 담는 JSON 전체 내보내기. 로그는 앱 저장소와 같은 인코더(JSONEncoder 기본값 —
/// 날짜는 2001-01-01 기준 초, 소수 그대로)로 쓴다. 다시 디코드해 인코드하면 저장본과 같은 바이트가 나온다.
///
/// 화면에서는 '백업'이라 부르지 않는다(2.2 리뷰): 앱에 이 파일을 다시 가져오는 경로가 없고(복원은 iCloud 백업),
/// AI 리포트·사진도 들어가지 않는다. `format` 식별자("divecore.backup")는 기계용이라 그대로 둔다 — 나중에 가져오기를
/// 만들면 이 값으로 파일을 알아본다.
nonisolated struct DiveLogJSONBackup: Codable {
    static let formatIdentifier = "divecore.backup"
    static let currentFormatVersion = 1

    var format: String
    var formatVersion: Int
    /// 날짜 필드의 해석 — Foundation JSONEncoder 기본값(timeIntervalSinceReferenceDate, 2001-01-01T00:00:00Z 기준 초).
    var dateEncoding: String
    var exportedAt: Date
    var appVersion: String
    var logs: [DiveLog]
    /// 다른 컴퓨터·로그북에서 가져온 다이브(읽기 전용 기록) — 이 앱의 로그와 섞지 않는다.
    var importedLogs: [ImportedDiveLog]

    init(logs: [DiveLog], importedLogs: [ImportedDiveLog], appVersion: String, exportedAt: Date = Date()) {
        self.format = Self.formatIdentifier
        self.formatVersion = Self.currentFormatVersion
        self.dateEncoding = "timeIntervalSinceReferenceDate"
        self.exportedAt = exportedAt
        self.appVersion = appVersion
        self.logs = logs
        self.importedLogs = importedLogs
    }

    private enum CodingKeys: String, CodingKey {
        case format, formatVersion, dateEncoding, exportedAt, appVersion, logs, importedLogs
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decodeIfPresent(String.self, forKey: .format) ?? Self.formatIdentifier
        formatVersion = try c.decodeIfPresent(Int.self, forKey: .formatVersion) ?? Self.currentFormatVersion
        dateEncoding = try c.decodeIfPresent(String.self, forKey: .dateEncoding) ?? "timeIntervalSinceReferenceDate"
        exportedAt = try c.decodeIfPresent(Date.self, forKey: .exportedAt) ?? Date(timeIntervalSinceReferenceDate: 0)
        appVersion = try c.decodeIfPresent(String.self, forKey: .appVersion) ?? ""
        logs = try c.decodeIfPresent([DiveLog].self, forKey: .logs) ?? []
        importedLogs = try c.decodeIfPresent([ImportedDiveLog].self, forKey: .importedLogs) ?? []
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}

// MARK: - File output

nonisolated enum DiveLogExportFile {
    /// 임시 폴더 아래 전용 하위 폴더 — 매 내보내기 전에 비운다(지난 파일이 쌓이지 않게, 공유 시트에 옛 파일이 섞이지 않게).
    static func exportDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("DiveCoreExport", isDirectory: true)
    }

    static func fileName(format: DiveLogExportFormat, scope: DiveLogExportScope, singleDate: Date?, now: Date = Date()) -> String {
        switch scope {
        case .single:
            let stamp = DiveLogExportFormatting.fileTimeStamp(singleDate ?? now)
            return "DiveCore-Dive-\(stamp).\(format.fileExtension)"
        case .all, .dateRange:
            // JSON도 'Backup'이라 부르지 않는다 — 이 앱은 이 파일을 다시 가져오지 못한다(복원은 iCloud 백업).
            return "DiveCore-Logs-\(DiveLogExportFormatting.fileDateStamp(now)).\(format.fileExtension)"
        }
    }

    struct Output {
        var url: URL
        var exportedCount: Int
        var skippedFreediveSessions: Int
    }

    /// 선택을 파일로 쓴다 — 무거운 문자열 조립이라 메인 밖(Task.detached)에서 부른다.
    static func write(selection: DiveLogExportSelection,
                      format: DiveLogExportFormat,
                      scope: DiveLogExportScope,
                      appVersion: String,
                      now: Date = Date(),
                      timeZone: TimeZone = .current) throws -> Output {
        let dir = exportDirectory()
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let singleDate = selection.logs.first?.date ?? selection.imported.first?.date
        let url = dir.appendingPathComponent(fileName(format: format, scope: scope, singleDate: singleDate, now: now))
        let data: Data
        var skipped = 0
        let count = selection.exportedCount(for: format)
        switch format {
        case .csv:
            data = Data(DiveLogCSVExporter.document(logs: selection.logs, imported: selection.imported, timeZone: timeZone).utf8)
        case .uddf:
            let result = UDDFWriter.document(logs: selection.logs, imported: selection.imported,
                                             generatorVersion: appVersion, exportedAt: now, timeZone: timeZone)
            data = Data(result.xml.utf8)
            skipped = result.skippedFreediveSessions
        case .json:
            data = try DiveLogJSONBackup(logs: selection.logs, importedLogs: selection.imported,
                                         appVersion: appVersion, exportedAt: now).encoded()
        }
        try data.write(to: url, options: [.atomic])
        return Output(url: url, exportedCount: count, skippedFreediveSessions: skipped)
    }
}
#endif
