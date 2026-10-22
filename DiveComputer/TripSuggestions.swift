//
//  TripSuggestions.swift
//  DiveComputer (iPhone)
//
//  2.2 wave1 (오너 결정 2026-09-27 §2·§11): 약 2일 · 약 100 km 규칙(TripGrouping)은 **여행 제안 휴리스틱**이다.
//  이 파일은 제안과 화면 요약을 계산만 한다 — 아무것도 저장하지 않는다. 사용자가 승인해야 Trip이 된다(TripLibrary.accept).
//  2.2 초판의 여행 이름(tripNames.v1)도 여행으로 저절로 옮기지 않는다 — 제안의 이름(힌트)으로만 보이고, 사용자가 묶기(또는
//  저장)를 눌러야 그 이름의 여행이 된다(리뷰 2026-09-27: 결정 §11 "사용자 승인 전에는 실제 Trip object로 확정 금지"에는
//  초판 이름에 대한 예외가 없다). 옛 맵은 읽기만 하므로 사용자가 입력한 이름은 어느 경로로도 지워지지 않는다.
//

import Foundation

// MARK: - Suggestions (pure)

enum TripSuggestions {
    /// 새 여행 제안의 최소 다이브 수 — 다이브 하나를 '하나의 여행으로 묶을까요?'라고 묻지 않는다.
    /// 예외는 2.2 초판에서 사용자가 이름을 붙인 다이브 하나짜리 여행 하나뿐이다(compute).
    static let minimumDivesForNewTrip = 2

    /// 로그 + 라이브러리 → 제안(최신 먼저). 순수·결정적(입력 순서와 무관 — TripGrouping.group이 정렬한다).
    ///  · 휴리스틱 묶음 하나마다, 아직 어느 여행에도 없는 다이브만 본다.
    ///  · 묶음이 승인한 여행 **하나**와 겹치면 그 여행에 더하자고 한다(여행 중에 이어진 다이브 — 다이브 하나여도).
    ///    이때 사용자가 닫은(또는 여행에서 뺀) 다이브만 **빼고** 나머지를 묻는다 — 뺀 다이브를 다시 묻지 않으면서도, 그 다이브가
    ///    같은 묶음에 남아 있다는 이유로 그 여행의 이후 '더하기' 제안이 전부 멈추지 않게(리뷰 2026-09-27: 첫날 체크아웃 다이브를
    ///    뺀 뒤 일주일 동안 이어진 다이브가 한 번도 제안되지 않았다).
    ///  · 어느 여행과도 겹치지 않으면 새 여행을 제안한다 — 단 닫은(뺀·해제한) 다이브가 하나라도 들어 있으면 묶음째 묻지 않는다
    ///    (다시 조르지 않는다). 다이브가 `minimumDivesForNewTrip`개 이상이어야 하고, 예외는 2.2 초판에서 사용자가 이름을 붙인
    ///    다이브 하나짜리 여행뿐이다 — 그 이름이 제안으로라도 보이지 않으면 사용자가 입력한 이름이 화면에서 사라진다.
    ///  · 여행 **둘 이상**과 겹치면 제안하지 않는다 — 어느 여행인지 추측하지 않는다(사용자가 직접 더할 수 있다).
    ///  새 여행 제안에는 옛 이름 맵(tripNames.v1, 2.2 초판)에서 찾은 이름을 힌트로 붙인다 — 찾는 규칙은 초판의
    ///  TripNameStore.claimedKeys 그대로(키 다이브 → 소속 다이브 겹침). 이미 여행이 된 기록(승인한 힌트)은 제외한다.
    static func compute(logs: [DiveLog], library: TripLibrary,
                        legacyNames: [UUID: TripNameRecord] = [:]) -> [TripSuggestion] {
        let owner = library.tripIDByDive
        let dismissed = library.dismissedDiveIDs
        var pending: [(kind: TripSuggestion.Kind, logs: [DiveLog])] = []
        for group in TripGrouping.group(logs) {
            let free = group.logs.filter { owner[$0.id] == nil }
            guard !free.isEmpty else { continue }
            let touched = Set(group.logs.compactMap { owner[$0.id] })
            if touched.count == 1, let tripID = touched.first {
                let offered = free.filter { !dismissed.contains($0.id) }
                if !offered.isEmpty { pending.append((.extend(tripID: tripID), offered)) }
            } else if touched.isEmpty, !free.contains(where: { dismissed.contains($0.id) }) {
                pending.append((.newTrip, free))      // 다이브 수는 힌트를 본 뒤에 판단한다
            }
        }

        let consumed = Set(library.consumedLegacyNameKeys)
        let hintable = legacyNames.filter { !consumed.contains($0.key) }
        // 초판은 다이브 하나짜리 묶음도 여행으로 보여 줬으므로, 힌트는 크기와 관계없이 모든 새 여행 후보에서 찾는다(초판의 표시와 같은 입력).
        let newTripSummaries = pending.filter { $0.kind == .newTrip }.map { TripGrouping.makeTrip($0.logs) }
        let claims = hintable.isEmpty ? [:] : TripNameStore.claimedKeys(trips: newTripSummaries, records: hintable)
        return pending.compactMap { item in
            let ids = item.logs.map(\.id)
            guard item.kind == .newTrip else { return TripSuggestion(kind: item.kind, diveIDs: ids) }
            if let first = ids.first, let key = claims[first], let name = hintable[key]?.name, !name.isEmpty {
                return TripSuggestion(kind: .newTrip, diveIDs: ids, hintName: name, hintKey: key)
            }
            return ids.count >= minimumDivesForNewTrip ? TripSuggestion(kind: .newTrip, diveIDs: ids) : nil
        }
    }
}

// MARK: - Summaries for the screen (pure)

enum TripResolver {
    /// 날짜 오름차순, 같은 시각이면 id 순 — TripGrouping.group과 같은 정렬.
    static func chronological(_ logs: [DiveLog]) -> [DiveLog] {
        logs.sorted { $0.date != $1.date ? $0.date < $1.date : $0.id.uuidString < $1.id.uuidString }
    }

    /// 승인한 여행 → 화면 요약(최신 여행 먼저). 요약의 id는 **여행 id**다.
    /// 소속 다이브를 지금 로그에서 찾는다. 한 다이브는 앞의 여행에만 보인다(깨진 저장본 대비 — tripIDByDive와 같은 규칙).
    /// 찾은 다이브가 하나도 없는 여행은 **숨길 뿐 지우지 않는다** — 로그가 아직 올라오지 않았을 수 있다(복원 중).
    static func summaries(library: TripLibrary, logs: [DiveLog]) -> [DiveTrip] {
        let byID = Dictionary(logs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let owner = library.tripIDByDive
        var out: [DiveTrip] = []
        for trip in library.trips {
            let members = trip.memberIDs.filter { owner[$0] == trip.id }.compactMap { byID[$0] }
            guard !members.isEmpty else { continue }
            out.append(TripGrouping.makeTrip(chronological(members), id: trip.id))
        }
        return out.sorted {
            $0.startDate != $1.startDate ? $0.startDate > $1.startDate : $0.id.uuidString > $1.id.uuidString
        }
    }

    /// 제안 → 화면 요약(id = 첫 다이브 id). 다이브를 하나도 찾지 못하면 nil.
    static func summary(for suggestion: TripSuggestion, logs: [DiveLog]) -> DiveTrip? {
        let wanted = Set(suggestion.diveIDs)
        let members = chronological(logs.filter { wanted.contains($0.id) })
        guard !members.isEmpty else { return nil }
        return TripGrouping.makeTrip(members)
    }

    /// 나누기에 넘길 다이브 시작 시각.
    static func diveDates(_ logs: [DiveLog]) -> [UUID: Date] {
        Dictionary(logs.map { ($0.id, $0.date) }, uniquingKeysWith: { first, _ in first })
    }

    /// 시간 순으로 바로 앞·뒤 여행(합치기 메뉴). `summaries`는 위 함수의 결과(최신 먼저).
    static func neighbors(of tripID: UUID, in summaries: [DiveTrip]) -> (previous: UUID?, next: UUID?) {
        let ordered = summaries.reversed().map(\.id)          // 오래된 여행 먼저
        guard let index = ordered.firstIndex(of: tripID) else { return (nil, nil) }
        return (index > 0 ? ordered[index - 1] : nil, index + 1 < ordered.count ? ordered[index + 1] : nil)
    }
}
