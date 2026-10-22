//
//  TripSuggestionsTests.swift
//  DiveComputerTests
//
//  2.2 wave1 (오너 결정 2026-09-27 §2·§11) — 약 2일 · 약 100 km 규칙은 **제안**이다.
//
//  고정하는 계약:
//   Q1  승인 전에는 아무것도 여행이 아니다 — 빈 라이브러리의 여행 요약은 0개, 휴리스틱 묶음은 제안으로만 나온다(2개 이상).
//   Q2  승인한 여행의 다이브는 제안에 다시 나오지 않고, 이어진 다이브는 그 여행에 '더하기'로 제안된다(하나여도).
//       여행 둘과 겹치는 묶음은 제안하지 않는다.
//   Q3  닫은(또는 뺀·해제한) 다이브가 하나라도 든 **새 여행** 제안은 다시 나오지 않는다 — 새 다이브가 이어져도.
//       여행에 **더하기** 제안은 그 다이브만 빼고 이어진 새 다이브를 묻는다 — 다이브 하나를 뺐다고 그 여행의 이후 제안이
//       전부 멈추지 않는다(리뷰 2026-09-27).
//   Q4  옛 이름 맵(tripNames.v1)의 이름은 새 여행 제안의 힌트가 된다(옮겨 간 키는 제외). 이름 붙은 다이브 하나짜리 여행도
//       제안으로 보인다 — 이름이 화면에서 사라지지 않게.
//   Q5  화면 요약: 승인한 여행은 저장된 id로 찾고, 다이브가 메모리에 없는 여행은 숨길 뿐 지우지 않으며,
//       한 다이브는 앞 여행에만 보인다. 앞·뒤 여행은 시간 순.
//   Q6  카드 사진 압축: 긴 변 1600 px, 품질 계단 0.8 → 0.5(목표 600 KB).
//   Q7  제안 카드의 질문·승인 버튼은 다이브 수를 따른다 — 하나면 단수 질문과 '저장', 여행에 이어진 다이브 하나는
//       "이 다이빙을 ‘여행’에 추가할까요?"(리뷰 2026-09-27: 복수 문구가 한 다이브 위에 떴다). 행과 미리보기가 같은 함수를 쓴다.
//

import XCTest
import UIKit
@testable import DiveComputer

final class TripSuggestionsTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private let base = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let hour: TimeInterval = 3600
    private let day: TimeInterval = 86_400
    private let seogwipo = DiveCoordinate(latitude: 33.2286, longitude: 126.5675)
    private let seoul = DiveCoordinate(latitude: 37.5665, longitude: 126.9780)

    private func log(at start: TimeInterval, entry: DiveCoordinate? = nil, location: String? = nil) -> DiveLog {
        DiveLog(date: base.addingTimeInterval(start), maxDepth: 18, avgDepth: 9, duration: 45 * 60, avgSAC: 15,
                startBar: 200, endBar: 60, tankConfig: TankConfig(), location: location, entryPoint: entry, diveMode: .scuba)
    }

    // MARK: - Q1

    func testQ1_nothingIsATripBeforeTheUserAccepts() {
        let a = log(at: 0, entry: seogwipo), b = log(at: 3 * hour, entry: seogwipo)
        let lone = log(at: 20 * day)
        let library = TripLibrary()
        XCTAssertTrue(TripResolver.summaries(library: library, logs: [a, b, lone]).isEmpty,
                      "승인한 여행이 없으면 여행 목록은 비어 있다 — 규칙으로 자동 확정하지 않는다")
        let suggestions = TripSuggestions.compute(logs: [a, b, lone], library: library)
        XCTAssertEqual(suggestions, [TripSuggestion(kind: .newTrip, diveIDs: [a.id, b.id])],
                       "다이브 하나짜리 묶음은 '하나의 여행으로 묶을까요?'라고 묻지 않는다")
        XCTAssertEqual(TripSuggestions.compute(logs: [lone, b, a], library: library), suggestions, "입력 순서와 무관")
    }

    func testQ1_acceptingTurnsTheSuggestionIntoATrip() throws {
        let a = log(at: 0, location: "Dahab"), b = log(at: 3 * hour, location: "Dahab")
        var library = TripLibrary()
        let suggestion = try XCTUnwrap(TripSuggestions.compute(logs: [a, b], library: library).first)
        let id = try XCTUnwrap(library.accept(suggestion, now: base))
        XCTAssertTrue(TripSuggestions.compute(logs: [a, b], library: library).isEmpty, "승인한 다이브는 다시 제안하지 않는다")
        let summaries = TripResolver.summaries(library: library, logs: [a, b])
        XCTAssertEqual(summaries.map(\.id), [id], "요약의 id는 저장된 여행 id")
        XCTAssertEqual(summaries.first?.logs.map(\.id), [a.id, b.id])
        XCTAssertEqual(summaries.first?.autoTitle, "Dahab")
    }

    // MARK: - Q2

    func testQ2_aDiveThatContinuesAnAcceptedTripIsOfferedAsAnAddition() throws {
        let a = log(at: 0, entry: seogwipo), b = log(at: 3 * hour, entry: seogwipo)
        var library = TripLibrary()
        let id = try XCTUnwrap(library.createTrip(name: "Jeju", diveIDs: [a.id, b.id], origin: .suggested, now: base))
        let c = log(at: day, entry: seogwipo)                                     // 다음 날 이어진 다이브 하나
        XCTAssertEqual(TripSuggestions.compute(logs: [a, b, c], library: library),
                       [TripSuggestion(kind: .extend(tripID: id), diveIDs: [c.id])],
                       "여행 중에 이어진 다이브는 새 여행이 아니라 그 여행에 더하자고 한다 — 하나여도")
    }

    func testQ2_aGroupTouchingTwoTripsIsNotGuessed() throws {
        // 두 여행 사이에 묶이지 않은 다이브가 둘 — 새 여행 조건(2개 이상)도 채우지만, 여행 둘과 이어진 묶음이라 묻지 않는다.
        let a = log(at: 0), b = log(at: 5 * hour), b2 = log(at: 9 * hour), c = log(at: day)
        var library = TripLibrary()
        library.createTrip(name: "A", diveIDs: [a.id], origin: .manual, now: base)
        library.createTrip(name: "C", diveIDs: [c.id], origin: .manual, now: base)
        XCTAssertTrue(TripSuggestions.compute(logs: [a, b, b2, c], library: library).isEmpty,
                      "어느 여행에 넣을지, 새 여행인지 추측하지 않는다 — 사용자가 직접 더하거나 만들 수 있다")
    }

    // MARK: - Q3

    func testQ3_dismissedDivesAreNotSuggestedAgainEvenWhenTheGroupGrows() throws {
        let a = log(at: 0), b = log(at: 3 * hour)
        var library = TripLibrary()
        let first = try XCTUnwrap(TripSuggestions.compute(logs: [a, b], library: library).first)
        library.dismiss(first, now: base)
        XCTAssertTrue(TripSuggestions.compute(logs: [a, b], library: library).isEmpty)
        let c = log(at: day)                                                      // 다음 날 이어진 다이브
        XCTAssertTrue(TripSuggestions.compute(logs: [a, b, c], library: library).isEmpty,
                      "닫은 다이브가 든 묶음은 커져도 다시 조르지 않는다")
        let later = [log(at: 30 * day), log(at: 30 * day + hour)]                 // 다른 여행은 여전히 제안된다
        XCTAssertEqual(TripSuggestions.compute(logs: [a, b, c] + later, library: library).map(\.diveIDs), [later.map(\.id)])
    }

    func testQ3_removedAndUngroupedDivesAreNotSuggestedBack() throws {
        let a = log(at: 0), b = log(at: 3 * hour), c = log(at: 6 * hour)
        var library = TripLibrary()
        let id = try XCTUnwrap(library.createTrip(name: "T", diveIDs: [a.id, b.id, c.id], origin: .suggested, now: base))
        library.removeDives([c.id], from: id, now: base)
        XCTAssertTrue(TripSuggestions.compute(logs: [a, b, c], library: library).isEmpty,
                      "여행에서 뺀 다이브를 곧바로 '다시 더할까요?'라고 묻지 않는다")
        library.deleteTrip(id, now: base)
        XCTAssertTrue(TripSuggestions.compute(logs: [a, b, c], library: library).isEmpty,
                      "해제한 여행의 다이브를 곧바로 다시 제안하지 않는다")
    }

    func testQ3_removingOneDiveDoesNotStopLaterAdditionsToThatTrip() throws {
        let d1 = log(at: 0), d2 = log(at: 3 * hour), d3 = log(at: 6 * hour)
        var library = TripLibrary()
        let id = try XCTUnwrap(library.createTrip(name: "T", diveIDs: [d1.id, d2.id, d3.id], origin: .suggested, now: base))
        library.removeDives([d1.id], from: id, now: base)                          // 첫날 체크아웃 다이브를 뺐다
        let d4 = log(at: day)                                                     // 다음 날 이어진 다이브
        XCTAssertEqual(TripSuggestions.compute(logs: [d1, d2, d3, d4], library: library),
                       [TripSuggestion(kind: .extend(tripID: id), diveIDs: [d4.id])],
                       "뺀 다이브가 같은 묶음에 남아 있어도, 이어진 새 다이브는 그 여행에 더하자고 한다 — 뺀 다이브는 묻지 않는다")

        let offered = try XCTUnwrap(TripSuggestions.compute(logs: [d1, d2, d3, d4], library: library).first)
        library.dismiss(offered, now: base)                                       // '더하기'를 한 번 닫았다
        XCTAssertTrue(TripSuggestions.compute(logs: [d1, d2, d3, d4], library: library).isEmpty, "닫은 다이브는 다시 묻지 않는다")
        let d5 = log(at: 2 * day)
        XCTAssertEqual(TripSuggestions.compute(logs: [d1, d2, d3, d4, d5], library: library),
                       [TripSuggestion(kind: .extend(tripID: id), diveIDs: [d5.id])],
                       "한 번 닫았다고 그 여행의 이후 다이브를 영영 묻지 않는 것은 아니다 — 새 다이브만 묻는다")
    }

    // MARK: - Q4

    func testQ4_legacyNamesBecomeHintsForNewTripSuggestions() throws {
        let a = log(at: 0), b = log(at: 3 * hour)
        let key = a.id
        let legacy: [UUID: TripNameRecord] = [key: TripNameRecord(name: "Red Sea 2026", memberIDs: [a.id, b.id, UUID()])]
        var library = TripLibrary()
        let suggestion = try XCTUnwrap(TripSuggestions.compute(logs: [a, b], library: library, legacyNames: legacy).first)
        XCTAssertEqual(suggestion.hintName, "Red Sea 2026", "사용자가 붙였던 이름을 잃지 않는다 — 제안의 이름으로 보인다")
        XCTAssertEqual(suggestion.hintKey, key)
        library.consumedLegacyNameKeys = [key]
        let again = try XCTUnwrap(TripSuggestions.compute(logs: [a, b], library: library, legacyNames: legacy).first)
        XCTAssertNil(again.hintName, "이미 여행으로 옮겨 간 이름은 다시 힌트로 쓰지 않는다")
    }

    func testQ4_aNamedSingleDiveTripIsStillOfferedWithItsName() throws {
        let lone = log(at: 0)
        let legacy: [UUID: TripNameRecord] = [lone.id: TripNameRecord(name: "Day trip", memberIDs: [lone.id])]
        XCTAssertTrue(TripSuggestions.compute(logs: [lone], library: TripLibrary()).isEmpty,
                      "이름이 없는 다이브 하나는 여전히 묻지 않는다")
        XCTAssertEqual(TripSuggestions.compute(logs: [lone], library: TripLibrary(), legacyNames: legacy),
                       [TripSuggestion(kind: .newTrip, diveIDs: [lone.id], hintName: "Day trip", hintKey: lone.id)],
                       "초판에서 이름 붙인 다이브 하나짜리 여행 — 제안으로라도 보여야 이름이 화면에서 사라지지 않는다")
        XCTAssertTrue(TripSuggestions.compute(logs: [lone], library: TripLibrary(consumedLegacyNameKeys: [lone.id]),
                                              legacyNames: legacy).isEmpty, "이미 여행이 된 이름은 다시 묻지 않는다")
        XCTAssertTrue(TripSuggestions.compute(logs: [lone],
                                              library: TripLibrary(dismissed: [DismissedTripSuggestion(memberIDs: [lone.id], dismissedAt: base)]),
                                              legacyNames: legacy).isEmpty, "닫은 제안은 다시 묻지 않는다")
    }

    // MARK: - Q5

    func testQ5_summariesHideButKeepTripsWhoseDivesAreNotLoaded() throws {
        let a = log(at: 0), b = log(at: 3 * hour), missing = UUID()
        var library = TripLibrary()
        let loaded = try XCTUnwrap(library.createTrip(name: "Loaded", diveIDs: [a.id, missing], origin: .manual, now: base))
        let ghost = try XCTUnwrap(library.createTrip(name: "Ghost", diveIDs: [UUID()], origin: .manual, now: base))
        let summaries = TripResolver.summaries(library: library, logs: [a, b])
        XCTAssertEqual(summaries.map(\.id), [loaded], "다이브를 하나도 찾지 못한 여행은 보이지 않는다")
        XCTAssertEqual(summaries.first?.diveCount, 1, "메모리에 없는 다이브는 세지 않는다")
        XCTAssertNotNil(library.trip(withID: ghost), "숨길 뿐 지우지 않는다 — 로그가 아직 올라오지 않았을 수 있다")
    }

    func testQ5_aDiveListedInTwoTripsShowsOnlyInTheFirst() throws {
        let a = log(at: 0), b = log(at: 3 * hour)
        let first = UUID(), second = UUID()
        let library = TripLibrary(trips: [Trip(id: first, name: "", memberIDs: [a.id], createdAt: base, origin: .manual),
                                          Trip(id: second, name: "", memberIDs: [a.id, b.id], createdAt: base, origin: .manual)])
        let summaries = TripResolver.summaries(library: library, logs: [a, b])
        XCTAssertEqual(summaries.first(where: { $0.id == first })?.logs.map(\.id), [a.id])
        XCTAssertEqual(summaries.first(where: { $0.id == second })?.logs.map(\.id), [b.id],
                       "깨진 저장본에서도 한 다이브가 두 여행에 보이지 않는다")
    }

    func testQ5_neighborsAreChronological() throws {
        let logs = (0..<3).map { log(at: Double($0) * 10 * day) }
        var library = TripLibrary()
        let ids = try logs.map { try XCTUnwrap(library.createTrip(name: nil, diveIDs: [$0.id], origin: .manual, now: base)) }
        let summaries = TripResolver.summaries(library: library, logs: logs)
        XCTAssertEqual(summaries.map(\.id), ids.reversed(), "최신 여행 먼저")
        XCTAssertTrue(TripResolver.neighbors(of: ids[1], in: summaries) == (ids[0], ids[2]))
        XCTAssertTrue(TripResolver.neighbors(of: ids[0], in: summaries) == (nil, ids[1]))
        XCTAssertTrue(TripResolver.neighbors(of: ids[2], in: summaries) == (ids[1], nil))
        XCTAssertTrue(TripResolver.neighbors(of: UUID(), in: summaries) == (nil, nil))
    }

    // MARK: - Q6 photo compression

    func testQ6_qualityStepsDownUntilTheTargetOrTheFloor() {
        var asked: [Int] = []
        let sizes: [Int: Int] = [80: 900_000, 70: 700_000, 60: 500_000, 50: 400_000]
        let data = DiverCardPhotoStore.encodeWithinTarget { q in
            let key = Int((q * 100).rounded())
            asked.append(key)
            return Data(count: sizes[key] ?? 0)
        }
        XCTAssertEqual(asked, [80, 70, 60], "목표(600 KB) 이하가 나오면 멈춘다")
        XCTAssertEqual(data?.count, 500_000)

        asked = []
        let floor = DiverCardPhotoStore.encodeWithinTarget { q in
            asked.append(Int((q * 100).rounded()))
            return Data(count: 2_000_000)
        }
        XCTAssertEqual(asked, [80, 70, 60, 50], "최저 품질 0.5에서 멈춘다")
        XCTAssertEqual(floor?.count, 2_000_000, "목표를 넘어도 사진은 저장한다 — 버리지 않는다")
        XCTAssertNil(DiverCardPhotoStore.encodeWithinTarget { _ in nil })
    }

    func testQ6_preparedJPEGUsesTheNewLongSide() throws {
        XCTAssertEqual(DiverCardPhotoStore.maxPixelLength, 1600)
        XCTAssertEqual(DiverCardPhotoStore.jpegQuality, 0.8, accuracy: 0.0001)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let big = UIGraphicsImageRenderer(size: CGSize(width: 3000, height: 4000), format: format).image { ctx in
            UIColor.darkGray.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 3000, height: 4000))
        }
        let data = try XCTUnwrap(DiverCardPhotoStore.preparedJPEG(from: big))
        let out = try XCTUnwrap(UIImage(data: data))
        XCTAssertEqual(max(out.size.width * out.scale, out.size.height * out.scale), 1600, accuracy: 1)
        XCTAssertLessThanOrEqual(data.count, DiverCardPhotoStore.targetMaxBytes)
    }

    // MARK: - Q7 wording by count

    func testQ7_questionAndAcceptKeysFollowTheDiveCount() {
        let one = [UUID()], two = [UUID(), UUID()], trip = UUID()
        let table: [(TripSuggestion, String, String)] = [
            (TripSuggestion(kind: .newTrip, diveIDs: two), "trip.suggestion.question", "trip.suggestion.accept"),
            (TripSuggestion(kind: .newTrip, diveIDs: one, hintName: "Day trip"), "trip.suggestion.question_one", "button.save"),
            (TripSuggestion(kind: .extend(tripID: trip), diveIDs: one), "trip.suggestion.extend_one_format", "trip.suggestion.accept_extend"),
            (TripSuggestion(kind: .extend(tripID: trip), diveIDs: two), "trip.suggestion.extend_format", "trip.suggestion.accept_extend"),
        ]
        for (suggestion, question, accept) in table {
            XCTAssertEqual(TripPresentation.questionKey(for: suggestion), question, "\(suggestion.kind) × \(suggestion.diveIDs.count)")
            XCTAssertEqual(TripPresentation.acceptKey(for: suggestion), accept, "\(suggestion.kind) × \(suggestion.diveIDs.count)")
        }
        let extendOne = TripSuggestion(kind: .extend(tripID: trip), diveIDs: one)
        XCTAssertTrue(TripPresentation.question(for: extendOne, tripTitles: [trip: "Jeju"]).contains("Jeju"), "여행 이름이 질문에 들어간다")
    }

    func testQ7_rowAndPreviewUseTheSameWordingFunctions() throws {
        let views = try String(contentsOf: repoRoot().appendingPathComponent("DiveComputer/TripViews.swift"), encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
        XCTAssertTrue(views.contains("private var acceptKey: String { TripPresentation.acceptKey(for: item.suggestion) }"), "제안 행")
        XCTAssertTrue(views.contains("Text(TripPresentation.acceptKey(for: current).localized)"), "미리보기")
        XCTAssertTrue(views.contains("question: TripPresentation.question(for: item.suggestion, tripTitles: titles)"), "행의 질문")
        XCTAssertFalse(views.contains("current.kind == .newTrip ? \"trip.suggestion.accept\""), "종전의 수와 무관한 선택")
    }
}
