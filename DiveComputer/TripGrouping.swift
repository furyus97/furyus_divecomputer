//
//  TripGrouping.swift
//  DiveComputer (iPhone)
//
//  2.2 (lane F): 로그북 '여행' 묶음 — 로그에서 유도하는 순수 계산.
//  2.2 wave1 (오너 결정 2026-09-27 §2·§11): 이 규칙은 **여행 제안 휴리스틱**이다. 여기서 나온 묶음은 곧바로 여행이 아니다 —
//  TripSuggestions가 "하나의 여행으로 묶을까요?" 제안으로 바꾸고, 사용자가 승인한 것만 TripStore(`trips.v1`)에 Trip으로 저장된다.
//  화면은 이 함수의 결과를 여행으로 그리지 않는다(TripsCardWiringTests W1).
//
//  규칙(오너 요청 2.2 #6 "여행 단위 묶음", 기준은 결정 §11에서 유지):
//   · 날짜순으로 이웃한 두 다이브는 **간격 ≤ 2일**이고 **약 100 km 안**이면 같은 여행이다.
//   · 간격은 앞 다이브가 **끝난** 시각(date + duration)부터 다음 다이브가 시작한 시각까지.
//   · 위치는 입수 좌표(없으면 출수 좌표)로만 비교한다. 어느 한쪽에 좌표가 없으면 **시간만으로** 묶는다
//     (위치 권한을 끈 사용자, GPS를 못 잡은 다이브의 로그도 여행이 된다).
//   · 장소 이름은 거리의 증거가 아니다 — 묶음 판정에 쓰지 않고 제목(autoTitle)과 검색에만 쓴다. 역지오코딩 이름은
//     언제나 좌표와 함께 오므로(resolveLocationName), 좌표 없이 이름만 있는 로그는 다이버가 직접 입력한 것이다
//     (updateDiveLog). 초판은 그런 경우 이름을 비교해서, 다합에서 GPS가 있는 'Dahab' 두 다이브 사이에 GPS 없이
//     'Blue Hole'이라고 적은 다이브가 끼면 1 km·하루 안의 한 주가 여행 셋으로 갈렸다(리뷰 F2).
//   · 여행 쪽 기준 위치는 **그 여행에서 가장 최근에 위치가 있던 다이브**다 — 이웃한 다이브끼리의 규칙이므로,
//     하루 80 km씩 이동하는 로드트립은 하나로 이어진다(의도).
//
//  CloudKit에 아무것도 올리지 않는다. 제안은 로그에서 매번 다시 계산하고, 승인한 여행(TripStore)과 2.2 초판의 이름 맵
//  (TripNameStore — 이제 읽기 전용 힌트)만 이 기기에 남는다.
//

import Foundation

// MARK: - Trip

/// 여행 요약 하나 — 로그의 부분집합과 그 요약. 화면이 쓰는 값이다(저장하지 않는다).
/// `id`: 승인한 여행이면 **저장된 Trip의 id**(TripResolver.summaries), 제안·휴리스틱 묶음이면 **첫(가장 이른) 다이브 id**
/// (TripNameStore의 키 규칙과 같다).
struct DiveTrip: Identifiable {
    let id: UUID
    /// 날짜 오름차순.
    let logs: [DiveLog]
    let startDate: Date
    /// 마지막 다이브가 끝난 시각(date + duration).
    let endDate: Date
    let totalBottomTime: TimeInterval
    /// 수심을 쓰는 로그의 최대 수심(m). 수심이 기록된 로그가 없으면(STA/DYN만 있는 여행) nil — '0.0 m'를 찍지 않는다.
    let maxDepthM: Double?
    /// 가장 많이 나온 장소 이름(원래 표기). 장소가 하나도 없으면 nil — 화면이 '여행 · 2026년 9월'로 대신한다.
    let autoTitle: String?

    var diveCount: Int { logs.count }
    var memberIDs: Set<UUID> { Set(logs.map(\.id)) }
    /// 목록·상세의 다이브 순서 — 로그북과 같은 최신순.
    var logsNewestFirst: [DiveLog] { logs.reversed() }
}

// MARK: - Grouping

enum TripGrouping {
    /// 같은 여행으로 이어지는 최대 간격 — 2일.
    static let maxGap: TimeInterval = 2 * 86_400
    /// 같은 여행으로 이어지는 최대 거리 — 약 100 km.
    static let maxDistanceMeters: Double = 100_000

    /// 로그 → 여행 목록(최신 여행 먼저). 입력 순서와 무관하게 결정적이다.
    static func group(_ logs: [DiveLog]) -> [DiveTrip] {
        guard !logs.isEmpty else { return [] }
        let sorted = logs.sorted {
            if $0.date != $1.date { return $0.date < $1.date }
            return $0.id.uuidString < $1.id.uuidString
        }

        var trips: [DiveTrip] = []
        var current: [DiveLog] = []
        var currentEnd = Date.distantPast
        var tripCoordinate: DiveCoordinate? = nil

        func flush() {
            guard !current.isEmpty else { return }
            trips.append(makeTrip(current))
            current = []
        }

        for log in sorted {
            let coordinate = self.coordinate(of: log)
            if current.isEmpty {
                current = [log]
            } else {
                let gap = log.date.timeIntervalSince(currentEnd)
                if joins(gap: gap, tripCoordinate: tripCoordinate, coordinate: coordinate) {
                    current.append(log)
                } else {
                    flush()
                    current = [log]
                    // 새 여행은 이전 여행의 위치를 물려받지 않는다 — 새 여행의 첫 다이브에 좌표가 없어도
                    // 다음 다이브를 이전 여행의 장소와 비교하지 않는다.
                    tripCoordinate = nil
                    currentEnd = .distantPast
                }
            }
            currentEnd = max(currentEnd, endDate(of: log))
            if let coordinate { tripCoordinate = coordinate }
        }
        flush()
        return trips.reversed()
    }

    /// 다음 다이브가 현재 여행에 이어지는가 — 규칙 전체가 이 함수 하나다(표 테스트 대상).
    /// 장소 이름은 인자가 아니다: 이름이 다르다는 것은 100 km를 넘었다는 증거가 아니다(파일 머리말).
    static func joins(gap: TimeInterval, tripCoordinate: DiveCoordinate?, coordinate: DiveCoordinate?) -> Bool {
        // 겹치는 기록(음수 간격)은 같은 여행이다 — 시계가 어긋난 가져온 로그도 여기로 온다.
        guard gap <= maxGap else { return false }
        guard let coordinate, let tripCoordinate else { return true }   // 좌표로 비교할 수 없으면 시간만
        return distanceMeters(coordinate, tripCoordinate) <= maxDistanceMeters
    }

    /// 입수 좌표, 없으면 출수 좌표. (0, 0)과 범위를 벗어난 값은 좌표가 아니다(미수신 기본값으로 쓰인 적이 있다).
    static func coordinate(of log: DiveLog) -> DiveCoordinate? {
        for point in [log.entryPoint, log.exitPoint] {
            guard let p = point else { continue }
            guard p.latitude.isFinite, p.longitude.isFinite,
                  abs(p.latitude) <= 90, abs(p.longitude) <= 180,
                  !(p.latitude == 0 && p.longitude == 0) else { continue }
            return p
        }
        return nil
    }

    /// 제목 집계용 장소 이름 — 앞뒤 공백 제거, 대소문자·발음 기호·전각/반각 무시. 비면 nil. (묶음 판정에는 쓰지 않는다.)
    static func foldedName(_ location: String?) -> String? {
        guard let raw = location?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        return raw.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// 두 좌표 사이의 대원 거리(m, haversine).
    static func distanceMeters(_ a: DiveCoordinate, _ b: DiveCoordinate) -> Double {
        let r = 6_371_000.0
        let lat1 = a.latitude * .pi / 180, lat2 = b.latitude * .pi / 180
        let dLat = lat2 - lat1
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * asin(min(1, sqrt(h)))
    }

    static func endDate(of log: DiveLog) -> Date {
        log.date.addingTimeInterval(max(0, log.duration.isFinite ? log.duration : 0))
    }

    /// 여행 요약. `logs`는 날짜 오름차순, 비어 있지 않다. id는 첫 다이브 id.
    static func makeTrip(_ logs: [DiveLog]) -> DiveTrip {
        makeTrip(logs, id: logs[0].id)
    }

    /// 여행 요약 — id를 정해서(승인한 여행은 저장된 id). `logs`는 날짜 오름차순, 비어 있지 않다.
    static func makeTrip(_ logs: [DiveLog], id: UUID) -> DiveTrip {
        let first = logs[0]
        let end = logs.map { endDate(of: $0) }.max() ?? first.date
        let total = logs.reduce(0.0) { $0 + max(0, $1.duration.isFinite ? $1.duration : 0) }
        // 수심은 로그북 행·헤더와 같은 판정(LogHeadline.usesDepth + 0.05 m 경계) — STA/DYN 세션의 0을 최대 수심으로 쓰지 않는다.
        let depths = logs.filter { LogHeadline.usesDepth($0) && $0.maxDepth > 0.05 }.map(\.maxDepth)
        return DiveTrip(id: id, logs: logs, startDate: first.date, endDate: end,
                        totalBottomTime: total, maxDepthM: depths.max(),
                        autoTitle: mostCommonLocation(logs))
    }

    /// 가장 많이 나온 장소 이름. 동률이면 여행에서 먼저 나온 이름. 표기는 그 이름이 처음 나온 로그의 원래 철자.
    static func mostCommonLocation(_ logs: [DiveLog]) -> String? {
        var counts: [String: Int] = [:]
        var firstSpelling: [String: String] = [:]
        var order: [String] = []
        for log in logs {
            guard let folded = foldedName(log.location),
                  let raw = log.location?.trimmingCharacters(in: .whitespacesAndNewlines) else { continue }
            if counts[folded] == nil {
                order.append(folded)
                firstSpelling[folded] = raw
            }
            counts[folded, default: 0] += 1
        }
        var best: String? = nil
        var bestCount = 0
        for key in order where (counts[key] ?? 0) > bestCount {
            best = key
            bestCount = counts[key] ?? 0
        }
        return best.flatMap { firstSpelling[$0] }
    }

    /// 검색 — 여행 제목(사용자 이름 포함)이나 소속 다이브의 장소·모드가 맞으면 보인다(로그북 검색과 같은 매칭).
    static func matches(_ trip: DiveTrip, title: String, query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        if title.localizedStandardContains(q) { return true }
        return trip.logs.contains {
            DiveLogSearch.matches(location: $0.location, modeName: ($0.diveMode ?? .scuba).localizedName, query: q)
        }
    }
}

// MARK: - Naming (local-only, legacy)
//
// 2.2 wave1: 이 이름 맵은 **읽기 전용 옛 저장본**이다. 화면은 더 이상 쓰지 않는다(이름은 승인한 Trip의 필드).
// 이름은 TripSuggestions가 새 여행 제안의 힌트로만 보여 주고, 사용자가 그 제안을 승인하면 그 이름의 여행이 된다(승인한 키는
// TripLibrary.consumedLegacyNameKeys에 남는다). 저절로 여행으로 옮기지 않는다 — 결정 §11(리뷰 2026-09-27). 원본은 그대로 두므로
// 사용자가 입력한 이름은 어느 경로로도 지워지지 않는다.
// `claimedKeys`/`resolve`가 힌트를 찾는 규칙이고, `settingName`은 옛 기록의 모양과 규칙을 정의하는 테스트 기준으로 남는다.

/// 사용자가 붙인 여행 이름 하나. 키(맵의 키)는 이름을 붙일 때의 첫 다이브 id이고, 그때의 소속 다이브 id를 함께 기억한다 —
/// 첫 다이브가 지워지거나 더 이른 다이브가 끼어들어 첫 다이브가 바뀌어도 이름을 다시 찾기 위해서다.
struct TripNameRecord: Codable, Equatable {
    var name: String
    var memberIDs: [UUID]

    init(name: String, memberIDs: [UUID]) {
        self.name = name
        self.memberIDs = memberIDs
    }

    private enum CodingKeys: String, CodingKey { case name, memberIDs }

    // 영속 타입 — 모든 필드 decodeIfPresent(CLAUDE.md: 기본값이 Codable 필드를 옵셔널로 만들지 않는다).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        memberIDs = try c.decodeIfPresent([UUID].self, forKey: .memberIDs) ?? []
    }
}

/// 여행 이름 맵 — **이 기기의 UserDefaults에만** 둔다(CloudKit 레코드 없음, 새 필드 없음).
/// 계정 삭제 목록(deleteAccount)과 '빈 저장소' 판정(hasLegacyLocalPayload) 둘 다 `allKeys`를 소비한다(AuthManager).
/// 빈 맵은 키를 지운다(`save`, 여행 상세의 이름 초기화) — 빈 값이 남으면 빈 저장소가 자료로 판정된다.
enum TripNameStore {
    // nonisolated: AuthManager의 nonisolated hasLegacyLocalPayload가 읽는다(이 타깃의 기본 격리는 MainActor).
    nonisolated static let key = "tripNames.v1"
    nonisolated static var allKeys: [String] { [key] }
    /// 이름 길이 상한 — 행 제목이 한 화면을 넘지 않게.
    static let maxNameLength = 60

    static func decode(_ data: Data?) -> [UUID: TripNameRecord] {
        guard let data, !data.isEmpty,
              let raw = try? JSONDecoder().decode([String: TripNameRecord].self, from: data) else { return [:] }
        var out: [UUID: TripNameRecord] = [:]
        for (k, v) in raw {
            guard let id = UUID(uuidString: k) else { continue }
            let trimmed = v.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            out[id] = TripNameRecord(name: trimmed, memberIDs: v.memberIDs)
        }
        return out
    }

    static func encode(_ records: [UUID: TripNameRecord]) -> Data {
        var raw: [String: TripNameRecord] = [:]
        for (k, v) in records { raw[k.uuidString] = v }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(raw)) ?? Data()
    }

    static func load(defaults: UserDefaults = .standard) -> [UUID: TripNameRecord] {
        decode(defaults.data(forKey: key))
    }

    static func save(_ records: [UUID: TripNameRecord], defaults: UserDefaults = .standard) {
        if records.isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(encode(records), forKey: key)
        }
    }

    /// 각 여행에 붙은 사용자 이름(여행 id → 이름). 규칙은 `claimedKeys` 하나다.
    static func resolve(trips: [DiveTrip], records: [UUID: TripNameRecord]) -> [UUID: String] {
        var result: [UUID: String] = [:]
        for (tripID, key) in claimedKeys(trips: trips, records: records) {
            if let name = records[key]?.name { result[tripID] = name }
        }
        return result
    }

    /// 여행 id → 그 여행이 가진 기록의 키. 기록 하나는 여행 하나에만 붙는다.
    ///  1) 기록의 키 = 여행의 첫 다이브 → 그대로.
    ///  2) 기록의 키가 여행의 다른 다이브(더 이른 다이브가 끼어들어 첫 다이브가 바뀐 경우) → 이른 다이브의 기록부터.
    ///  3) 키 다이브가 사라진 경우(삭제) → 이름 붙일 때의 소속 다이브와 가장 많이 겹치는 여행. 동률이면 키 문자열 순.
    /// 여행이 둘로 갈라지면 키 다이브가 있는 쪽만 이름을 가진다(1·2단계가 먼저 소비하므로 3단계가 복제하지 않는다).
    static func claimedKeys(trips: [DiveTrip], records: [UUID: TripNameRecord]) -> [UUID: UUID] {
        guard !records.isEmpty, !trips.isEmpty else { return [:] }
        let ordered = trips.sorted {
            if $0.startDate != $1.startDate { return $0.startDate < $1.startDate }
            return $0.id.uuidString < $1.id.uuidString
        }
        var result: [UUID: UUID] = [:]
        var claimed = Set<UUID>()
        for trip in ordered where records[trip.id] != nil {
            result[trip.id] = trip.id
            claimed.insert(trip.id)
        }
        for trip in ordered where result[trip.id] == nil {
            for log in trip.logs where !claimed.contains(log.id) && records[log.id] != nil {
                result[trip.id] = log.id
                claimed.insert(log.id)
                break
            }
        }
        let remaining = records.keys.filter { !claimed.contains($0) }.sorted { $0.uuidString < $1.uuidString }
        guard !remaining.isEmpty else { return result }
        for trip in ordered where result[trip.id] == nil {
            let members = trip.memberIDs
            var bestKey: UUID? = nil
            var bestOverlap = 0
            for key in remaining where !claimed.contains(key) {
                let overlap = records[key].map { $0.memberIDs.filter(members.contains).count } ?? 0
                if overlap > bestOverlap {
                    bestOverlap = overlap
                    bestKey = key
                }
            }
            if let bestKey {
                result[trip.id] = bestKey
                claimed.insert(bestKey)
            }
        }
        return result
    }

    /// 여행에 이름을 붙이거나(비어 있지 않은 이름) 지운다(빈 이름 → 자동 이름으로). 새 맵을 돌려준다.
    ///  · 이 여행이 가진 기록은 교체(또는 삭제)한다. 다른 여행이 가진 기록은 키 그대로 — 그 여행들의 이름은 바뀌지 않는다.
    ///  · 어느 여행도 갖지 않은 기록 중 **이 여행을 가리키는 것**(키나 소속 다이브가 이 여행 안 — 이름 붙은 두 여행이 합쳐진
    ///    경우의 다른 쪽 이름)은 지운다. 남기면 이름을 초기화했을 때 그 이름이 2·3단계로 되살아나 자동 이름 대신 보인다.
    ///  · 그 밖의 주인 없는 기록은 **남긴다**. 그 다이브들이 아직 메모리에 없을 수 있다(복원 중 등) — 종전처럼 이름을 바꿀
    ///    때마다 정리하면, 로그가 덜 올라온 순간의 이름 변경 한 번이 다른 여행 이름을 영구히 지웠다(리뷰). 다이브가 정말
    ///    지워진 기록은 어느 여행과도 겹치지 않아 표시되지 않고, 계정 삭제가 키째 지운다.
    static func settingName(_ name: String?, for trip: DiveTrip, allTrips: [DiveTrip],
                            records: [UUID: TripNameRecord]) -> [UUID: TripNameRecord] {
        let trimmed = String((name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxNameLength))
        let claims = claimedKeys(trips: allTrips, records: records)
        let ownKey = claims[trip.id]
        let claimedByOthers = Set(claims.filter { $0.key != trip.id }.map(\.value))
        let members = trip.memberIDs
        var kept: [UUID: TripNameRecord] = [:]
        for (key, record) in records {
            if claimedByOthers.contains(key) {
                kept[key] = record
                continue
            }
            if key == ownKey { continue }
            let pointsIntoThisTrip = members.contains(key) || record.memberIDs.contains(where: members.contains)
            if !pointsIntoThisTrip { kept[key] = record }
        }
        if !trimmed.isEmpty {
            kept[trip.id] = TripNameRecord(name: trimmed, memberIDs: trip.logs.map(\.id))
        }
        return kept
    }
}
