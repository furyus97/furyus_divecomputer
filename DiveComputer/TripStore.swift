//
//  TripStore.swift
//  DiveComputer (iPhone)
//
//  2.2 wave1 (오너 결정 2026-09-27 §2·§11): 여행은 **사용자가 승인한 것만** 저장한다.
//
//  무엇이 바뀌었나:
//   · 2.2 레인 F 초판은 로그북 '여행'을 로그에서 매번 계산해 곧바로 여행으로 보여 줬다(약 2일 · 약 100 km 규칙,
//     TripGrouping). 오너 결정: 그 규칙은 **제안**일 뿐이다. 사용자가 "묶기"를 누르기 전에는 Trip을 만들지 않는다.
//   · 저장하는 것은 이 파일의 `TripLibrary` 하나다 — 승인된 여행(Trip), 닫은 제안(다시 묻지 않기 위해),
//     그리고 옛 이름 맵(tripNames.v1)에서 여행으로 옮겨 간 기록의 키.
//   · 한 다이브는 많아야 한 여행에 속한다. 모든 조작(추가·옮기기·합치기·나누기)이 이 불변식을 지킨다.
//
//  저장 위치: **이 기기의 UserDefaults만**(`trips.v1`) — CloudKit 레코드도 새 필드도 없다(여행 이름 문구가 그렇게 말한다).
//  계정 삭제(deleteAccount)와 '빈 저장소' 판정(hasLegacyLocalPayload)이 `allKeys`를 소비한다(AuthManager).
//  모든 영속 필드는 decodeIfPresent — 기본값이 있어도 키가 없는 옛 JSON을 읽을 수 있어야 한다(CLAUDE.md).
//

import Foundation

// MARK: - Model

/// 여행이 어떻게 생겼는가. 모르는 값(미래 빌드)은 `.manual`로 읽는다 — 사용자가 만든 것으로 다루는 쪽이 보수적이다.
nonisolated enum TripOrigin: String, Codable, Equatable {
    /// 제안(TripSuggestions — 2.2 초판 이름을 힌트로 단 제안 포함)을 사용자가 승인했다.
    case suggested
    /// 사용자가 직접 만들었다(새 여행, 나누기로 생긴 뒤쪽 여행).
    case manual

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TripOrigin(rawValue: raw) ?? .manual
    }
}

/// 승인된 여행 하나.
nonisolated struct Trip: Codable, Equatable, Identifiable {
    var id: UUID
    /// 사용자가 붙인 이름. 비어 있으면 화면이 자동 이름(가장 많이 나온 장소 → '여행 · 2026년 9월')을 쓴다.
    var name: String
    /// 소속 다이브 id. 로그에서 지워졌거나 아직 메모리에 없는 id도 남겨 둔다(복원 중에 조작이 기록을 지우지 않게).
    var memberIDs: [UUID]
    var createdAt: Date
    var origin: TripOrigin

    init(id: UUID = UUID(), name: String = "", memberIDs: [UUID], createdAt: Date, origin: TripOrigin) {
        self.id = id
        self.name = name
        self.memberIDs = memberIDs
        self.createdAt = createdAt
        self.origin = origin
    }

    private enum CodingKeys: String, CodingKey { case id, name, memberIDs, createdAt, origin }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let members = try c.decodeIfPresent([UUID].self, forKey: .memberIDs) ?? []
        memberIDs = members
        // id가 없는 기록: 무작위 id를 주면 읽을 때마다 바뀌어(화면이 매번 다시 디코드한다) 상세 화면이 여행을 잃는다.
        // 첫 소속 다이브 id로 결정적으로 정한다 — 한 다이브는 한 여행에만 속하므로 다른 여행과 겹치지 않는다.
        id = try c.decodeIfPresent(UUID.self, forKey: .id)
            ?? members.min(by: { $0.uuidString < $1.uuidString })
            ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? .distantPast
        origin = try c.decodeIfPresent(TripOrigin.self, forKey: .origin) ?? .manual
    }
}

/// 사용자가 닫은 제안 — 그때의 다이브 id. 이 다이브 중 하나라도 들어 있는 제안은 다시 띄우지 않는다(TripSuggestions).
/// 여행에서 뺀 다이브와 해제한 여행의 다이브도 여기에 남는다 — 빼자마자 같은 제안이 다시 뜨면 조르는 것이다.
nonisolated struct DismissedTripSuggestion: Codable, Equatable {
    var memberIDs: [UUID]
    var dismissedAt: Date

    init(memberIDs: [UUID], dismissedAt: Date) {
        self.memberIDs = memberIDs
        self.dismissedAt = dismissedAt
    }

    private enum CodingKeys: String, CodingKey { case memberIDs, dismissedAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        memberIDs = try c.decodeIfPresent([UUID].self, forKey: .memberIDs) ?? []
        dismissedAt = try c.decodeIfPresent(Date.self, forKey: .dismissedAt) ?? .distantPast
    }
}

/// `trips.v1`에 저장하는 전부.
nonisolated struct TripLibrary: Codable, Equatable {
    var trips: [Trip] = []
    var dismissed: [DismissedTripSuggestion] = []
    /// 옛 이름 맵(tripNames.v1)에서 여행으로 옮겨 간 기록의 키 — 제안의 이름(힌트)으로 쓰였고 사용자가 그 제안을 승인했다
    /// (저절로 옮기지 않는다, 결정 §11). **옛 맵 자체는 다시 쓰지 않는다**(사용자가 입력한 이름을 잃지 않게 — 원본은 그대로 남는다).
    var consumedLegacyNameKeys: [UUID] = []

    init(trips: [Trip] = [], dismissed: [DismissedTripSuggestion] = [], consumedLegacyNameKeys: [UUID] = []) {
        self.trips = trips
        self.dismissed = dismissed
        self.consumedLegacyNameKeys = consumedLegacyNameKeys
    }

    private enum CodingKeys: String, CodingKey { case trips, dismissed, consumedLegacyNameKeys }

    /// 배열은 원소 단위로 관대하게 읽는다 — 원소 하나가 깨졌다고 나머지 여행 전부를 버리지 않는다.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trips = (try? c.decodeIfPresent([LossyElement<Trip>].self, forKey: .trips))??.compactMap(\.value) ?? []
        dismissed = (try? c.decodeIfPresent([LossyElement<DismissedTripSuggestion>].self, forKey: .dismissed))??
            .compactMap(\.value) ?? []
        consumedLegacyNameKeys = (try? c.decodeIfPresent([LossyElement<UUID>].self, forKey: .consumedLegacyNameKeys))??
            .compactMap(\.value) ?? []
    }

    /// 저장할 것이 없다 — 이때는 키를 지운다(빈 값이 남으면 '빈 저장소' 판정이 자료로 센다).
    var isEmpty: Bool { trips.isEmpty && dismissed.isEmpty && consumedLegacyNameKeys.isEmpty }
}

/// 배열 원소 하나를 실패 없이 읽는다(실패하면 nil).
nonisolated struct LossyElement<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

/// 여행 제안 하나 — 저장하지 않는다(로그와 라이브러리에서 매번 계산한다, TripSuggestions).
nonisolated struct TripSuggestion: Identifiable, Equatable {
    enum Kind: Equatable {
        /// 이 다이브들을 새 여행으로 묶자.
        case newTrip
        /// 이 다이브들을 이미 승인한 여행에 더하자(여행 중에 이어진 다이브).
        case extend(tripID: UUID)
    }

    let kind: Kind
    /// 아직 어느 여행에도 속하지 않은 다이브, 시작 시각 오름차순. 비어 있지 않다.
    let diveIDs: [UUID]
    /// 옛 이름 맵(tripNames.v1)에서 찾은 이름 — 새 여행 제안에만. 승인하면 여행 이름이 된다.
    let hintName: String?
    let hintKey: UUID?

    init(kind: Kind, diveIDs: [UUID], hintName: String? = nil, hintKey: UUID? = nil) {
        self.kind = kind
        self.diveIDs = diveIDs
        self.hintName = hintName
        self.hintKey = hintKey
    }

    /// 목록 식별자 — 첫 다이브(와 더할 여행). 한 다이브는 많아야 한 제안에 들어간다.
    var id: String {
        let first = diveIDs.first?.uuidString ?? "-"
        switch kind {
        case .newTrip: return "new-\(first)"
        case .extend(let tripID): return "extend-\(tripID.uuidString)-\(first)"
        }
    }
}

// MARK: - Operations (pure)

nonisolated extension TripLibrary {
    /// 이름 길이 상한 — TripNameStore와 같다(행 제목이 한 화면을 넘지 않게).
    nonisolated static let maxNameLength = 60

    nonisolated static func cleanedName(_ name: String?) -> String {
        String((name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxNameLength))
    }

    func trip(withID id: UUID) -> Trip? { trips.first { $0.id == id } }

    /// 다이브 → 그 다이브를 가진 여행. 저장본이 깨져 한 다이브가 두 여행에 있으면 앞의 여행이 가진다(표시와 같은 규칙).
    var tripIDByDive: [UUID: UUID] {
        var out: [UUID: UUID] = [:]
        for trip in trips {
            for id in trip.memberIDs where out[id] == nil { out[id] = trip.id }
        }
        return out
    }

    var assignedDiveIDs: Set<UUID> { Set(trips.flatMap(\.memberIDs)) }
    var dismissedDiveIDs: Set<UUID> { Set(dismissed.flatMap(\.memberIDs)) }

    private static func unique(_ ids: [UUID]) -> [UUID] {
        var seen = Set<UUID>()
        return ids.filter { seen.insert($0).inserted }
    }

    /// 다이브를 모든 여행에서 뺀다(옮기기의 앞 절반). `except` 여행은 건드리지 않는다. 사용자의 옮기기로 빈 여행은 지운다 —
    /// 보이지 않는 빈 여행이 영원히 남지 않게. (다이브가 메모리에 없어 비어 **보이는** 여행은 지우지 않는다 — 여기는
    /// memberIDs 자체가 빈 경우만.)
    private mutating func detach(_ ids: Set<UUID>, except keep: UUID?) {
        for index in trips.indices where trips[index].id != keep {
            trips[index].memberIDs.removeAll { ids.contains($0) }
        }
        trips.removeAll { $0.id != keep && $0.memberIDs.isEmpty }
    }

    private mutating func recordDismissal(_ ids: [UUID], now: Date) {
        let ids = Self.unique(ids)
        guard !ids.isEmpty else { return }
        dismissed.append(DismissedTripSuggestion(memberIDs: ids, dismissedAt: now))
    }

    /// 새 여행. 다른 여행에 있던 다이브는 이 여행으로 **옮긴다**. 다이브가 없으면 만들지 않는다(nil).
    @discardableResult
    mutating func createTrip(name: String?, diveIDs: [UUID], origin: TripOrigin, now: Date,
                             id: UUID = UUID()) -> UUID? {
        let ids = Self.unique(diveIDs)
        guard !ids.isEmpty, trip(withID: id) == nil else { return nil }
        detach(Set(ids), except: nil)
        trips.append(Trip(id: id, name: Self.cleanedName(name), memberIDs: ids, createdAt: now, origin: origin))
        return id
    }

    /// 이름 바꾸기. 빈 이름 → 자동 이름.
    mutating func rename(_ tripID: UUID, to name: String?) {
        guard let index = trips.firstIndex(where: { $0.id == tripID }) else { return }
        trips[index].name = Self.cleanedName(name)
    }

    /// 다이브 추가 — 다른 여행에 있던 다이브는 옮긴다.
    mutating func addDives(_ diveIDs: [UUID], to tripID: UUID) {
        guard trip(withID: tripID) != nil else { return }
        let ids = Self.unique(diveIDs)
        guard !ids.isEmpty else { return }
        detach(Set(ids), except: tripID)
        guard let index = trips.firstIndex(where: { $0.id == tripID }) else { return }
        let existing = Set(trips[index].memberIDs)
        trips[index].memberIDs += ids.filter { !existing.contains($0) }
    }

    /// 다이브 빼기. 뺀 다이브는 '닫은 제안'으로 기록한다 — 같은 여행에 다시 넣자는 제안이 곧바로 뜨지 않게.
    /// 마지막 다이브를 빼면 여행을 지운다(해제와 같다 — 화면이 해제 확인을 거친다).
    mutating func removeDives(_ diveIDs: [UUID], from tripID: UUID, now: Date) {
        guard let index = trips.firstIndex(where: { $0.id == tripID }) else { return }
        let remove = Set(diveIDs)
        let removed = trips[index].memberIDs.filter { remove.contains($0) }
        guard !removed.isEmpty else { return }
        trips[index].memberIDs.removeAll { remove.contains($0) }
        if trips[index].memberIDs.isEmpty { trips.remove(at: index) }
        recordDismissal(removed, now: now)
    }

    /// 여행 해제 — 여행만 지우고 다이브 기록은 그대로다. 그 다이브들은 다시 제안하지 않는다.
    mutating func deleteTrip(_ tripID: UUID, now: Date) {
        guard let index = trips.firstIndex(where: { $0.id == tripID }) else { return }
        let members = trips[index].memberIDs
        trips.remove(at: index)
        recordDismissal(members, now: now)
    }

    /// 합치기 — `source`의 다이브를 `target`으로. target의 id·출처·만든 날은 그대로, 이름은 target의 이름(비었으면 source의 이름).
    mutating func merge(_ sourceID: UUID, into targetID: UUID) {
        guard sourceID != targetID,
              let source = trip(withID: sourceID),
              let targetIndex = trips.firstIndex(where: { $0.id == targetID }) else { return }
        let existing = Set(trips[targetIndex].memberIDs)
        trips[targetIndex].memberIDs += Self.unique(source.memberIDs).filter { !existing.contains($0) }
        if trips[targetIndex].name.isEmpty { trips[targetIndex].name = source.name }
        trips.removeAll { $0.id == sourceID }
    }

    /// 나누기 — `diveID`와 그 뒤(시작 시각 순) 다이브를 새 여행(직접 만든 여행, 이름 없음)으로 옮긴다.
    /// 양쪽 모두 (시각을 아는) 다이브가 남을 때만(첫 다이브에서 나누면 아무것도 하지 않는다). 시각을 모르는 다이브(메모리에 없음)는
    /// 원래 여행에 남긴다 — 보이지 않는 것을 어느 쪽에 둘지 추측하지 않는다.
    @discardableResult
    mutating func split(_ tripID: UUID, at diveID: UUID, diveDates: [UUID: Date], now: Date,
                        newID: UUID = UUID()) -> UUID? {
        guard let index = trips.firstIndex(where: { $0.id == tripID }),
              trips[index].memberIDs.contains(diveID),
              let pivot = diveDates[diveID],
              trip(withID: newID) == nil else { return nil }
        func isAfterPivot(_ id: UUID) -> Bool {
            guard let date = diveDates[id] else { return false }
            if date != pivot { return date > pivot }
            return id.uuidString >= diveID.uuidString   // 같은 시각이면 id 순(TripGrouping.group의 정렬과 같다)
        }
        let moving = trips[index].memberIDs.filter(isAfterPivot)
        let staying = trips[index].memberIDs.filter { !isAfterPivot($0) }
        // 앞쪽에 **시각을 아는** 다이브가 하나는 남아야 한다 — 보이지 않는 다이브만 남기면 이름 붙은 앞쪽 여행이 화면에서
        // 사라지고 보이는 다이브는 전부 이름 없는 새 여행으로 간다(첫 보이는 다이브에서 나눈 것과 같다).
        guard !moving.isEmpty, staying.contains(where: { diveDates[$0] != nil }) else { return nil }
        trips[index].memberIDs = staying
        let sorted = moving.sorted {
            let a = diveDates[$0] ?? .distantPast, b = diveDates[$1] ?? .distantPast
            return a != b ? a < b : $0.uuidString < $1.uuidString
        }
        trips.append(Trip(id: newID, name: "", memberIDs: sorted, createdAt: now, origin: .manual))
        return newID
    }

    /// 제안 승인. 새 여행이면 제안 출처(`.suggested`)의 여행을 만들고, 옛 이름 힌트를 썼다면 그 키를 '옮겨 감'으로 남긴다.
    /// 그 사이 다른 여행에 들어간 다이브(오래된 제안)는 옮기지 않는다 — 승인은 묶이지 않은 다이브만 묶는다.
    @discardableResult
    mutating func accept(_ suggestion: TripSuggestion, now: Date, id: UUID = UUID()) -> UUID? {
        let assigned = assignedDiveIDs
        let free = suggestion.diveIDs.filter { !assigned.contains($0) }
        guard !free.isEmpty else { return nil }
        switch suggestion.kind {
        case .newTrip:
            guard let created = createTrip(name: suggestion.hintName, diveIDs: free, origin: .suggested,
                                           now: now, id: id) else { return nil }
            if let key = suggestion.hintKey, !consumedLegacyNameKeys.contains(key) {
                consumedLegacyNameKeys.append(key)
            }
            return created
        case .extend(let tripID):
            guard trip(withID: tripID) != nil else { return nil }
            addDives(free, to: tripID)
            return tripID
        }
    }

    /// 제안 닫기 — 다시 묻지 않는다.
    mutating func dismiss(_ suggestion: TripSuggestion, now: Date) {
        recordDismissal(suggestion.diveIDs, now: now)
    }
}

// MARK: - Store (local UserDefaults)

enum TripStore {
    // nonisolated: AuthManager의 nonisolated hasLegacyLocalPayload가 읽는다(이 타깃의 기본 격리는 MainActor).
    nonisolated static let key = "trips.v1"
    /// 읽을 수 없는 저장본을 덮어쓰기 전에 옮겨 두는 곳 — 사용자가 승인한 여행을 조용히 잃지 않게.
    nonisolated static let corruptBackupKey = "trips.v1.corruptBackup"
    nonisolated static var allKeys: [String] { [key, corruptBackupKey] }

    nonisolated static func decode(_ data: Data?) -> TripLibrary {
        guard let data, !data.isEmpty,
              let library = try? JSONDecoder().decode(TripLibrary.self, from: data) else { return TripLibrary() }
        return library
    }

    /// 저장본이 있는데 읽히지 않는가(JSON이 아님 등). 이때는 덮어쓰기 전에 백업한다.
    nonisolated static func isUndecodable(_ data: Data?) -> Bool {
        guard let data, !data.isEmpty else { return false }
        return (try? JSONDecoder().decode(TripLibrary.self, from: data)) == nil
    }

    nonisolated static func encode(_ library: TripLibrary) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(library)) ?? Data()
    }

    nonisolated static func load(defaults: UserDefaults = .standard) -> TripLibrary {
        decode(defaults.data(forKey: key))
    }

    /// 쓰기 전에 부를 것 — 읽을 수 없는 저장본이 있으면 백업 키로 옮긴다(이미 백업이 있으면 그대로 둔다: 첫 원본이 가장 값지다).
    nonisolated static func backUpUndecodableData(defaults: UserDefaults = .standard) {
        let current = defaults.data(forKey: key)
        guard isUndecodable(current), defaults.object(forKey: corruptBackupKey) == nil else { return }
        defaults.set(current, forKey: corruptBackupKey)
    }

    /// 저장 — 빈 라이브러리는 키를 지운다.
    nonisolated static func save(_ library: TripLibrary, defaults: UserDefaults = .standard) {
        backUpUndecodableData(defaults: defaults)
        if library.isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(encode(library), forKey: key)
        }
    }
}
