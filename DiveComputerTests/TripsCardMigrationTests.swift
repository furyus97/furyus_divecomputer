//
//  TripsCardMigrationTests.swift
//  DiveComputerTests
//
//  2.2 wave1 (오너 결정 2026-09-27 §2·§10·§11) — 옛 저장본을 새 결정으로 옮기는 두 이전.
//
//  고정하는 계약:
//   M1  tripNames.v1(2.2 초판의 여행 이름)은 **저절로 여행이 되지 않는다** — 결정 §11 "사용자 승인 전에는 실제 Trip object로
//       확정 금지"에는 초판 이름에 대한 예외가 없다(리뷰 2026-09-27; 종전에는 모호하지 않은 이름을 목록을 열 때 여행으로 옮겼다).
//       이름은 새 여행 제안의 이름(힌트)으로 보이고, 사용자가 묶기/저장을 누를 때만 그 이름의 여행이 되며 키가 '옮겨 감'으로 남는다.
//       이름 붙은 다이브 하나짜리 여행도 제안으로 보인다. 옛 맵은 다시 쓰지 않는다 — 사용자가 입력한 이름은 사라지지 않는다.
//   M2  카드 사진 정비: 초판의 백업 제외 표시를 지우고, 긴 변이 1600 px보다 큰 사진만 한 번 다시 줄인다 — 새 파일을 먼저 쓰고
//       확인한 뒤 교체한다. 읽을 수 없는 파일은 건드리지 않고, 한 번 줄인 사진은 다시 압축하지 않는다(화질 손실 누적 없음).
//

import XCTest
import UIKit
import ImageIO
@testable import DiveComputer

final class TripsCardMigrationTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func slice(_ s: String, from: String, to: String) throws -> String {
        let start = try XCTUnwrap(s.range(of: from), "앵커 없음: \(from)")
        let end = try XCTUnwrap(s.range(of: to, range: start.upperBound..<s.endIndex), "끝 앵커 없음: \(to)")
        return String(s[start.lowerBound..<end.lowerBound])
    }

    private let base = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let hour: TimeInterval = 3600
    private let day: TimeInterval = 86_400

    private func log(at start: TimeInterval) -> DiveLog {
        DiveLog(date: base.addingTimeInterval(start), maxDepth: 18, avgDepth: 9, duration: 45 * 60, avgSAC: 15,
                startBar: 200, endBar: 60, tankConfig: TankConfig(), diveMode: .scuba)
    }

    // MARK: - M1 legacy trip names

    func testM1_aLegacyNameIsASuggestionUntilTheUserAcceptsIt() throws {
        let a = log(at: 0), b = log(at: 3 * hour)
        let legacy = [a.id: TripNameRecord(name: "Anilao", memberIDs: [a.id, b.id])]
        var library = TripLibrary()
        // 초판에서 이름 붙인, 모호하지 않은 여행 — 그래도 목록을 여는 것만으로는 여행이 되지 않는다.
        let suggestion = try XCTUnwrap(TripSuggestions.compute(logs: [a, b], library: library, legacyNames: legacy).first)
        XCTAssertEqual(suggestion, TripSuggestion(kind: .newTrip, diveIDs: [a.id, b.id], hintName: "Anilao", hintKey: a.id),
                       "사용자가 입력한 이름 그대로, 제안의 이름으로 보인다")
        XCTAssertTrue(TripResolver.summaries(library: library, logs: [a, b]).isEmpty, "승인 전에는 여행이 아니다")
        XCTAssertTrue(library.isEmpty, "제안 계산은 아무것도 저장하지 않는다")

        let now = base.addingTimeInterval(99)
        let id = try XCTUnwrap(library.accept(suggestion, now: now))
        let trip = try XCTUnwrap(library.trip(withID: id))
        XCTAssertEqual(trip.name, "Anilao", "승인하면 그 이름의 여행이 된다")
        XCTAssertEqual(trip.memberIDs, [a.id, b.id])
        XCTAssertEqual(trip.origin, .suggested)
        XCTAssertEqual(trip.createdAt, now)
        XCTAssertEqual(library.consumedLegacyNameKeys, [a.id])
        XCTAssertTrue(TripSuggestions.compute(logs: [a, b], library: library, legacyNames: legacy).isEmpty,
                      "승인한 다이브와 이름은 다시 제안하지 않는다")
    }

    func testM1_namesThatDoNotMatchTheCurrentGroupStillShowAsHints() throws {
        let a = log(at: 0), b = log(at: 3 * hour), c = log(at: day)
        let cases: [(String, [UUID: TripNameRecord], [DiveLog], String)] = [
            ("소속 목록이 없는 초판 초기 기록", [a.id: TripNameRecord(name: "X", memberIDs: [])], [a, b], "X"),
            ("다이브 일부가 아직 로그에 없다(복원 중)", [a.id: TripNameRecord(name: "X", memberIDs: [a.id, b.id, UUID()])], [a, b], "X"),
            ("묶음이 달라졌다(다이브가 더 붙었다)", [a.id: TripNameRecord(name: "Long weekend", memberIDs: [a.id, b.id])], [a, b, c],
             "Long weekend"),
        ]
        for (why, legacy, logs, name) in cases {
            let suggestions = TripSuggestions.compute(logs: logs, library: TripLibrary(), legacyNames: legacy)
            XCTAssertEqual(suggestions.map(\.hintName), [name], "이름이 제안으로 보여야 한다: \(why)")
        }
    }

    /// 제안은 목록 화면이 그릴 때마다 계산된다 — 계산이 저장소를 쓰는 길이 없어야 한다(저장은 묶기/닫기뿐).
    func testM1_nothingWritesATripWithoutATap() throws {
        let suggestions = compact(try source("DiveComputer/TripSuggestions.swift"))
        XCTAssertFalse(suggestions.contains("createTrip("), "제안 계산 파일이 여행을 만들면 안 된다")
        XCTAssertFalse(suggestions.contains("TripLegacyNameMigration"), "초판 이름을 저절로 여행으로 옮기던 이전")
        XCTAssertFalse(suggestions.contains("TripStore."), "제안 계산은 저장소를 읽지도 쓰지도 않는다")
    }

    // MARK: - M2 card photos

    private func tempBase() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("TripsCardMigrationTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func jpeg(width: CGFloat, height: CGFloat, quality: CGFloat = 0.85) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            UIColor.black.setFill()
            ctx.fill(CGRect(x: width * 0.1, y: height * 0.4, width: width * 0.8, height: height * 0.1))
        }
        return try XCTUnwrap(image.jpegData(compressionQuality: quality))
    }

    private func longestSide(_ data: Data) -> CGFloat? { DiverCardPhotoStore.pixelLongestSide(of: data) }

    /// 초판(2.2 TestFlight) 저장본의 모양 — 1800 px JPEG, 폴더·파일 백업 제외.
    private func seedFirstEditionPhoto(base: URL, side: DiverCardPhotoSide, data: Data) throws {
        var dir = DiverCardPhotoStore.directory(base: base)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var file = DiverCardPhotoStore.url(for: side, base: base)
        try data.write(to: file)
        var excluded = URLResourceValues()
        excluded.isExcludedFromBackup = true
        try dir.setResourceValues(excluded)
        try file.setResourceValues(excluded)
    }

    private func isExcluded(_ url: URL) throws -> Bool {
        var u = url
        u.removeAllCachedResourceValues()
        return try u.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true
    }

    func testM2_firstEditionPhotosAreRecompressedOnceAndIncludedInBackup() throws {
        let base = try tempBase()
        let original = try jpeg(width: 1800, height: 1135)
        try seedFirstEditionPhoto(base: base, side: .front, data: original)
        let small = try jpeg(width: 1200, height: 757)
        try seedFirstEditionPhoto(base: base, side: .back, data: small)

        XCTAssertEqual(DiverCardPhotoStore.maintainStoredPhotos(base: base), [.front], "긴 변이 상한보다 큰 사진만 다시 줄인다")
        let front = try XCTUnwrap(DiverCardPhotoStore.load(.front, base: base))
        XCTAssertEqual(try XCTUnwrap(longestSide(front)), 1600, accuracy: 1)
        XCTAssertEqual(DiverCardPhotoStore.load(.back, base: base), small, "이미 작은 사진은 바이트까지 그대로")
        XCTAssertFalse(try isExcluded(DiverCardPhotoStore.directory(base: base)), "폴더의 백업 제외 표시를 지운다")
        XCTAssertFalse(try isExcluded(DiverCardPhotoStore.url(for: .front, base: base)))
        XCTAssertFalse(try isExcluded(DiverCardPhotoStore.url(for: .back, base: base)))

        XCTAssertEqual(DiverCardPhotoStore.maintainStoredPhotos(base: base), [], "멱등 — 한 번 줄인 사진은 다시 압축하지 않는다")
        XCTAssertEqual(DiverCardPhotoStore.load(.front, base: base), front, "화질 손실이 쌓이지 않는다")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: DiverCardPhotoStore.directory(base: base).path)
        XCTAssertEqual(Set(leftovers), ["front.jpg", "back.jpg"], "임시 파일이 남지 않는다: \(leftovers)")
    }

    func testM2_unreadableOrMissingFilesAreLeftAlone() throws {
        let base = try tempBase()
        XCTAssertEqual(DiverCardPhotoStore.maintainStoredPhotos(base: base), [], "폴더가 없으면 할 일이 없다")
        let garbage = Data("not an image".utf8)
        try seedFirstEditionPhoto(base: base, side: .front, data: garbage)
        XCTAssertEqual(DiverCardPhotoStore.maintainStoredPhotos(base: base), [])
        XCTAssertEqual(DiverCardPhotoStore.load(.front, base: base), garbage, "읽을 수 없는 파일은 지우지도 바꾸지도 않는다")
    }

    /// 카드 화면을 열지 않는 사용자의 사진도 백업 제외 표시가 지워지고 줄어들어야 한다 — 앱 시작에서 한 번, 메인 밖에서.
    func testM2_maintenanceIsScheduledAtLaunchOffTheMainThread() throws {
        let app = compact(try source("DiveComputer/ContentView.swift"))
        XCTAssertTrue(app.contains("DiverCardPhotoStore.scheduleMaintenance()"))
        let store = compact(try source("DiveComputer/DiverCard.swift"))
        let schedule = try slice(store, from: "static func scheduleMaintenance() {", to: "}")
        XCTAssertTrue(schedule.contains("Task.detached(priority: .utility) { maintainStoredPhotos()"), "재압축은 디코드·인코딩 — 메인에서 돌리지 않는다")
    }

    func testM2_replacementWritesTheNewFileBeforeTouchingTheOriginal() throws {
        let store = compact(try source("DiveComputer/DiverCard.swift"))
        let replace = try slice(store, from: "private static func replaceWithRecompressed(", to: "static func scheduleMaintenance(")
        let write = try XCTUnwrap(replace.range(of: "try smaller.write(to: temp, options: [.completeFileProtection])"),
                                  "새 파일을 완전 파일 보호로 먼저 쓴다")
        let verify = try XCTUnwrap(replace.range(of: "let written = try? Data(contentsOf: temp), written == smaller"))
        let swap = try XCTUnwrap(replace.range(of: "try FileManager.default.replaceItemAt(fileURL, withItemAt: temp)"))
        XCTAssertLessThan(write.lowerBound, verify.lowerBound)
        XCTAssertLessThan(verify.lowerBound, swap.lowerBound, "확인한 뒤에만 교체한다")
        XCTAssertFalse(replace.contains("removeItem(at: fileURL)"), "원본을 먼저 지우지 않는다")
        let maintain = try slice(store, from: "static func maintainStoredPhotos(", to: "private static func replaceWithRecompressed(")
        XCTAssertTrue(maintain.contains("longest > maxPixelLength + 0.5"), "재압축 판단은 픽셀 크기로만")
        XCTAssertTrue(maintain.contains("writeLock.lock()"), "화면의 저장과 겹치지 않게 같은 잠금 아래에서")
    }
}
