//
//  FreediveHeldSampleTests.swift
//  DiveComputerTests
//
//  프리다이브 서브 잠수의 '반복된 초' 표시(FreediveSubDive.heldSampleIndices)를 읽는 자리.
//
//  워치는 잠수 중 매초 화면의 수심을 남긴다(샘플 index = 잠수 시작 후 초). 권한 한계(약 6 m) 아래에서 새 측정이 5 s 넘게
//  도착하지 않으면 그 초의 값은 마지막 측정의 반복이고, 워치가 그 index를 표시한다. 반복은 측정이 아니다:
//   · 분석(FreediveDiveAnalysis) — 바닥 구간 경계 앞 4개 샘플(heldGuardSamples) 안에 반복이 있으면 그 경계를 언제 지났는지 모른다.
//     그 경계에 기대는 속도·바닥 시간은 '—'다. 경계가 반복에서 충분히 떨어진 측정 사이에 있으면 반복 구간이 있어도 값은 그대로다.
//     (3차 점검 158: 종전에는 경계 바로 앞 하나만 봤다 — 반복이 끝나고 새 측정이 도착해도 워치가 그 값을 필터를 지나서야 보여 주므로
//     반복 직후 몇 초는 표시 없는 옛 값·중간 값으로 남는다. FreediveHeldGuardTests)
//   · UDDF 내보내기 — 반복된 초는 waypoint로 싣지 않는다. 반복 직후의 옛 값 그대로(직전 반복값과 같은 값)와 중간 값일 수 있는 첫 샘플
//     하나도 싣지 않는다. 남은 waypoint의 시각은 그대로다(뒤 샘플을 당기지 않는다).
//   · iCloud 사본 — 1 MB 한계로 샘플을 1/2로 줄일 때 표시도 남은 샘플의 새 index로 옮긴다. 샘플을 빼면 표시도 뺀다.
//   · 동기화 — 이 기기의 샘플을 되돌려 실을 때 표시도 함께 싣는다.
//   · 표시가 없는 옛 기록은 전부 측정으로 읽는다(종전 동작).
//

import XCTest
import CloudKit
@testable import DiveComputer

@MainActor
final class FreediveHeldSampleTests: XCTestCase {

    private typealias A = FreediveDiveAnalysis

    private func sub(samples: [Double], held: [Int]?, duration: TimeInterval? = nil, id: UUID = UUID()) -> FreediveSubDive {
        var s = FreediveSubDive(id: id, index: 1, maxDepth: samples.max() ?? 0, duration: duration ?? Double(samples.count - 1),
                                surfaceIntervalBefore: 0)
        s.depthSamples = samples
        s.heldSampleIndices = held
        s.startedAt = Date(timeIntervalSince1970: 1_780_000_000)
        return s
    }

    private func freediveLog(_ subs: [FreediveSubDive]) -> DiveLog {
        var log = DiveLog(date: Date(timeIntervalSince1970: 1_780_000_000), maxDepth: subs.map(\.maxDepth).max() ?? 0, avgDepth: 0,
                          duration: subs.reduce(0) { $0 + $1.duration }, avgSAC: 0, startBar: 0, endBar: 0,
                          tankConfig: TankConfig(), diveMode: .freedive)
        log.freediveDiscipline = "CWT"
        log.freediveSubDives = subs
        return log
    }

    // 2.1.2 기록의 모양: CM이 6.5 m까지 주고, HK 값 하나(6.9 m)가 온 뒤 16초 동안 새 측정이 없다가 상승 중 CM이 돌아온다.
    // index 6에 HK 값이 도착 — 7~11은 도착 5 s 안(표시 없음), 12~21은 반복(표시).
    private let singleHK: [Double] = [2.0, 3.0, 4.0, 5.0, 6.0, 6.5]
        + Array(repeating: 6.9, count: 16)
        + [6.5, 6.0, 5.0, 4.0, 3.0, 2.0, 1.0, 0.2, 0.2]
    private let singleHKHeld = Array(12...21)

    // 20 m 잠수, HK가 20 s마다: CM 2·4·6 m → 6 m가 붙잡힘(3~7 표시 없음, 8~21 반복) → 20 m 도착(22, 23~27 표시 없음, 28~41 반복)
    // → 상승 중 CM 6·4·2·0.2 m.
    private let sparse: [Double] = [2.0, 4.0, 6.0]
        + Array(repeating: 6.0, count: 19)
        + Array(repeating: 20.0, count: 20)
        + [6.0, 4.0, 2.0, 0.2]
    private let sparseHeld = Array(8...21) + Array(28...41)

    // MARK: - 분석

    /// 바닥 구간(최대의 90 %)의 두 경계가 모두 반복에서 충분히 떨어진 측정 사이에 있으면, 가운데 반복 구간이 있어도 값은 시각 그대로 계산된다.
    ///   반복(12~21) 뒤 측정 5개(22~26: 6.8 · 6.9 · 6.9 · 6.9 · 6.8)가 이어진 다음 CM이 6.5 → 6.0 m로 내려간다.
    ///   최대 6.9 → 구간 6.21 m. 진입 = 4 + (6.21−6.0)/0.5 = 4.42 s, 이탈 = 27 + (6.5−6.21)/0.5 = 27.58 s(6.5 → 6.0),
    ///   수면(0.5 m) = 33 + (1.0−0.5)/0.8 = 33.625 s. 이탈 경계의 앞 4개 샘플(24~27)에 반복이 없다.
    private let cleanAfterHeld: [Double] = [2.0, 3.0, 4.0, 5.0, 6.0, 6.5]
        + Array(repeating: 6.9, count: 16)
        + [6.8, 6.9, 6.9, 6.9, 6.8, 6.5, 6.0, 5.0, 4.0, 3.0, 2.0, 1.0, 0.2, 0.2]
    func testCrossingsBetweenMeasurementsAreExactDespiteAHeldRunInBetween() throws {
        let tl = A.timeline(samples: cleanAfterHeld, duration: Double(cleanAfterHeld.count - 1), heldIndices: singleHKHeld)
        XCTAssertFalse(tl.resampled, "매초 샘플이 있는 잠수를 펼쳤다 — 시간축이 늘어난다")
        XCTAssertEqual(tl.points.filter(\.held).map { Int($0.t) }, singleHKHeld)
        let m = try XCTUnwrap(A.depthMetrics(points: tl.points))
        XCTAssertEqual(try XCTUnwrap(m.descentSpeed), (6.21 - 2.0) / 4.42, accuracy: 1e-9)
        // 이탈: 마지막 구간 안 샘플은 27(6.5), 다음 28(6.0).
        let tExit = 27 + (6.5 - 6.21) / (6.5 - 6.0)
        let tSurface = 33 + (1.0 - 0.5) / 0.8
        XCTAssertEqual(try XCTUnwrap(m.ascentSpeed), (6.21 - 0.5) / (tSurface - tExit), accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(m.bottomTime), tExit - 4.42, accuracy: 1e-9)
        // 표시가 없어도(옛 기록) 같은 값이다 — 경계가 측정 사이이기 때문이다.
        XCTAssertEqual(A.depthMetrics(points: A.timeline(samples: cleanAfterHeld, duration: Double(cleanAfterHeld.count - 1)).points), m)
    }

    /// 2.1.2 기록의 잠수 #16(워치 AbnormalFreediveReplayTests와 같은 값 — 6.6 m 아래 16초는 HK 값 6.93 m 하나뿐이고, 그 가운데
    /// 뒤 10초가 반복이다). 하강 경계는 반복에서 먼 CM 측정 사이라 값은 측정 시각 그대로다: 하강 0.379 m/s.
    /// 3차 점검(158) 의도적 변경: 상승 경계(바닥 구간을 나오는 6.30 → 6.05 m)는 반복이 끝난 직후 3번째 샘플이라 이제 '—'다 —
    /// 반복 직후 몇 초는 필터를 지나는 중의 값(6.93 → 6.50 → 6.30 → 6.05: 0.2~0.4 m/s로 내려오다 4.99로 1.06 m/s 뛴다)이라 진짜 측정 시각이
    /// 아니다. 종전 0.472 m/s · 19.5 s는 그 값에 기댄 것이다. 반복된 초를 기록에서 빼면(샘플 36개를 45 s에 펼치면) 0.295 · 12.2 s가 되는 것은 여전히 아니다.
    func testTheRecordedSingleValueDipKeepsItsMeasuredSpeeds() throws {
        let samples: [Double] = [2.16, 2.43, 2.75, 3.09, 3.40, 3.80, 4.21, 4.62, 5.08, 5.52, 5.88, 6.35, 6.55]
            + Array(repeating: 6.93, count: 16)
            + [6.50, 6.30, 6.05, 4.99, 4.68, 4.27, 3.82, 3.49, 2.96, 2.82, 2.47, 1.78, 1.15, 0.64, 0.3, 0.2, 0.2]
        XCTAssertEqual(samples.count, 46)
        var s = sub(samples: samples, held: Array(19...28), duration: 45)
        s.maxDepth = 6.93
        let row = try XCTUnwrap(A.depthSession([s]).rows.first)
        XCTAssertFalse(row.resampled, "매초 샘플이 있는 잠수를 펼쳤다")
        let m = try XCTUnwrap(row.metrics)
        XCTAssertEqual(try XCTUnwrap(m.descentSpeed), 0.3789, accuracy: 0.0005)
        XCTAssertNil(m.ascentSpeed, "반복 직후 3번째 샘플에서 바닥 구간을 나온 것으로 읽었다 — 필터를 지나는 중의 값이다")
        XCTAssertNil(m.bottomTime, "이탈 시각을 모르는데 바닥 시간을 냈다")
        // UDDF: 반복(19~28) 뒤 CM이 처음 돌아온 6.50 m(29 s)는 중간 값일 수 있어 싣지 않는다. 6.30 m(30 s)부터 싣고, 마지막 waypoint는 45 s다.
        let waypoints = UDDFWriter.freediveWaypoints(samples: samples, heldIndices: s.heldSampleIndices)
        XCTAssertNil(waypoints.first { $0.depth == 6.50 }, "반복 직후의 첫 샘플이 측정처럼 실렸다")
        XCTAssertEqual(waypoints.first { $0.depth == 6.30 }?.t, 30)
        XCTAssertEqual(waypoints.last?.t, 45)
        XCTAssertEqual(waypoints.count, 35)
    }

    /// 경계 바로 앞의 샘플이 반복이면 그 경계는 모른다: 6 m에 붙잡힌 값 뒤에 20 m가 도착했다면, 18 m를 지난 순간은 그 사이
    /// 20 s 가운데 어디든이다. 하강·상승 속도와 바닥 시간이 전부 '—'(nil)다. 표시가 없으면(대조) 평탄 구간을 측정으로 읽은 값이 나온다.
    func testACrossingBehindAHeldRunIsUnknown() throws {
        let duration = Double(sparse.count - 1)
        let marked = try XCTUnwrap(A.depthMetrics(points: A.timeline(samples: sparse, duration: duration, heldIndices: sparseHeld).points))
        XCTAssertEqual(marked.turnDepth, 20, accuracy: 1e-9)
        XCTAssertNil(marked.descentSpeed, "반복 구간 끝에서 바닥 구간에 들어간 것으로 읽었다 — 진입 시각은 모른다")
        XCTAssertNil(marked.ascentSpeed, "반복 구간 끝에서 바닥 구간을 나온 것으로 읽었다 — 이탈 시각은 모른다")
        XCTAssertNil(marked.bottomTime)
        let control = try XCTUnwrap(A.depthMetrics(points: A.timeline(samples: sparse, duration: duration).points))
        XCTAssertNotNil(control.descentSpeed, "대조 불성립")
        XCTAssertNotNil(control.ascentSpeed, "대조 불성립")
        XCTAssertEqual(try XCTUnwrap(control.bottomTime), 20.0, accuracy: 1.0, "대조: 평탄 구간 20 s가 바닥 시간으로 읽힌다")
    }

    /// 한쪽 경계만 반복 뒤에 있으면 그쪽만 모른다.
    func testOnlyTheSideBehindAHeldRunIsUnknown() throws {
        // 진입은 반복 뒤(모름), 이탈과 수면은 반복에서 먼 측정 사이(앎).
        let samples: [Double] = [2, 4, 6] + Array(repeating: 6.0, count: 10) + [20, 20, 20, 20, 20, 19, 16, 12, 8, 4, 1, 0.2]
        let held = Array(8...12)
        let m = try XCTUnwrap(A.depthMetrics(points: A.timeline(samples: samples, duration: Double(samples.count - 1),
                                                                 heldIndices: held).points))
        XCTAssertNil(m.descentSpeed)
        XCTAssertNil(m.bottomTime, "진입을 모르는데 바닥 시간을 냈다")
        // 구간 18 m. 이탈 = 18 + (19−18)/3 = 18.3333 s, 수면 = 23 + (1−0.5)/0.8 = 23.625 s.
        XCTAssertEqual(try XCTUnwrap(m.ascentSpeed), 17.5 / (23.625 - (18 + 1.0 / 3)), accuracy: 1e-9)

        // 수면에 닿기 직전의 샘플이 반복이면 상승 속도도 모른다.
        let late: [Double] = [2, 6, 12, 20, 19, 12, 6, 3, 3, 3, 3, 0.2]
        let lateMetrics = try XCTUnwrap(A.depthMetrics(points: A.timeline(samples: late, duration: Double(late.count - 1),
                                                                           heldIndices: [8, 9, 10]).points))
        XCTAssertNil(lateMetrics.ascentSpeed, "반복 구간 끝에서 수면에 닿은 것으로 읽었다")
        XCTAssertNotNil(lateMetrics.descentSpeed)
        XCTAssertNotNil(lateMetrics.bottomTime)
    }

    /// 세션 표: 반복 뒤의 경계 때문에 값이 없는 잠수는 평균에서 빠지고(값이 있는 잠수만 평균), 턴 수심은 그대로 보인다.
    func testTheSessionReadsTheMarksFromTheSubDive() throws {
        var a = sub(samples: singleHK, held: singleHKHeld)
        a.index = 1
        var b = sub(samples: sparse, held: sparseHeld)
        b.index = 2
        let session = A.depthSession([a, b])
        XCTAssertEqual(session.rows.count, 2)
        XCTAssertNotNil(session.rows[0].metrics?.descentSpeed)
        XCTAssertNil(session.rows[1].metrics?.descentSpeed)
        XCTAssertNil(session.rows[1].metrics?.bottomTime)
        XCTAssertEqual(session.rows[1].turnDepth, 20, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(session.averageDescent), try XCTUnwrap(session.rows[0].metrics?.descentSpeed), accuracy: 1e-9,
                       "값을 모르는 잠수가 평균에 들어갔다")
        XCTAssertFalse(session.anyResampled)
    }

    // MARK: - UDDF

    /// 반복된 초는 waypoint로 싣지 않는다. 남은 waypoint의 divetime은 샘플 index 그대로(잠수 시작 후 초)이고, 마지막 waypoint는
    /// 잠수 시간에 닿는다 — 샘플을 건너뛴 기록처럼 시각이 당겨지지 않는다.
    func testUDDFOmitsHeldSecondsAndKeepsTheTrueTimes() throws {
        let s = sub(samples: singleHK, held: singleHKHeld)
        let dive = try XCTUnwrap(UDDFWriter.freediveDives(freediveLog([s])).first)
        // 3차 점검(158): 반복(12~21) 직후의 첫 샘플(22 s, CM이 처음 돌아온 6.5 m)은 중간 값일 수 있어 싣지 않는다.
        let expectedTimes = singleHK.indices.filter { !singleHKHeld.contains($0) && $0 != 22 }.map(Double.init)
        XCTAssertEqual(dive.samples.map(\.t), expectedTimes)
        XCTAssertEqual(dive.samples.map(\.depth), expectedTimes.map { singleHK[Int($0)] })
        XCTAssertEqual(dive.samples.last?.t, s.duration, "마지막 waypoint가 잠수 시간에 닿지 않는다")
        XCTAssertFalse(dive.samples.contains { $0.t == 22 }, "반복 직후의 첫 샘플이 측정처럼 실렸다")
        XCTAssertTrue(dive.samples.contains { $0.t == 23 && $0.depth == 6.0 })

        let xml = UDDFWriter.document(logs: [freediveLog([s])], imported: [], generatorVersion: "test").xml
        let times = xml.components(separatedBy: "<divetime>").dropFirst().compactMap { $0.components(separatedBy: "<").first }
        XCTAssertEqual(times.compactMap(Double.init), expectedTimes, "UDDF의 divetime이 남은 샘플의 초가 아니다")
        XCTAssertTrue(xml.contains("<waypoint><depth>6.00</depth><divetime>23</divetime></waypoint>"))
        XCTAssertFalse(xml.contains("<divetime>22</divetime>"), "반복 직후의 첫 샘플이 실렸다")
        XCTAssertFalse(xml.contains("<divetime>15</divetime>"), "반복된 초가 측정처럼 실렸다")

        // 표시가 없는 옛 기록은 매초를 싣는다.
        let legacy = try XCTUnwrap(UDDFWriter.freediveDives(freediveLog([sub(samples: singleHK, held: nil)])).first)
        XCTAssertEqual(legacy.samples.map(\.t), singleHK.indices.map(Double.init))
        XCTAssertEqual(UDDFWriter.freediveWaypoints(samples: [1, 2, 3], heldIndices: [7, -1]).map(\.t), [0, 1, 2],
                       "범위를 벗어난 표시가 샘플을 지웠다")
    }

    // MARK: - 저장 형식

    /// 표시는 옵셔널 키다 — 없는 옛 기록(157 이하)을 읽고, 있으면 왕복한다. 표시가 없으면 키를 쓰지 않는다.
    func testTheMarksAreAnOptionalKey() throws {
        let legacy = #"{"id":"7C6C6E7B-6C6D-4B9B-8A39-0C9B3C4C1A11","index":1,"maxDepth":7,"duration":12,"surfaceIntervalBefore":0,"depthSamples":[4,7,7]}"#
        let old = try JSONDecoder().decode(FreediveSubDive.self, from: Data(legacy.utf8))
        XCTAssertNil(old.heldSampleIndices)
        XCTAssertEqual(old.depthSamples, [4, 7, 7])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(old), as: UTF8.self).contains("heldSampleIndices"))
        var marked = old
        marked.heldSampleIndices = [2]
        let data = try JSONEncoder().encode(marked)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"heldSampleIndices\":[2]"))
        XCTAssertEqual(try JSONDecoder().decode(FreediveSubDive.self, from: data), marked)
    }

    // MARK: - iCloud 사본

    private func subDives(in record: CKRecord) throws -> [FreediveSubDive] {
        let json = try XCTUnwrap(record["freediveSubDivesJSON"] as? String, "서브 잠수 필드가 없다")
        return try JSONDecoder().decode([FreediveSubDive].self, from: Data(json.utf8))
    }

    /// 한계 안의 기록은 표시를 그대로 싣는다(새 CloudKit 필드가 아니다 — 이미 있는 JSON 필드 안의 키다).
    func testTheCloudCopyCarriesTheMarks() throws {
        let s = sub(samples: singleHK, held: singleHKHeld)
        let back = try subDives(in: freediveLog([s]).toCKRecord())
        XCTAssertEqual(back.first?.heldSampleIndices, singleHKHeld)
        XCTAssertEqual(back.first?.depthSamples, singleHK)
    }

    /// 1 MB 한계로 샘플을 1/2로 줄이면 표시도 남은 샘플(짝수 index)의 새 index로 옮긴다 — 표시가 다른 샘플을 가리키거나
    /// 범위를 벗어나지 않는다.
    func testDownsamplingTheCloudCopyMovesTheMarksWithTheirSamples() throws {
        // 60개 잠수 × 1,200 샘플(긴 소수) — 900 KB를 넘겨 샘플이 줄어든다.
        let held = [10, 11, 12, 13, 400, 401, 1199]
        let subs: [FreediveSubDive] = (0..<60).map { n in
            let samples = (0..<1200).map { 5.0 + Double($0) * 0.0123456789 + Double(n) * 0.000111 }
            var s = sub(samples: samples, held: held)
            s.index = n + 1
            return s
        }
        let original = Dictionary(uniqueKeysWithValues: subs.map { ($0.id, $0) })
        let back = try subDives(in: freediveLog(subs).toCKRecord())
        XCTAssertEqual(back.count, subs.count)
        var reduced = 0
        for s in back {
            let source = try XCTUnwrap(original[s.id])
            let samples = try XCTUnwrap(s.depthSamples, "샘플이 통째로 빠졌다 — 이 픽스처는 줄이기 단계에서 멈춰야 한다")
            let marks = s.heldSampleIndices ?? []
            guard samples.count < 1200 else {
                XCTAssertEqual(marks, held)
                continue
            }
            reduced += 1
            let factor = 1200 / samples.count
            XCTAssertEqual(samples.count * factor, 1200)
            XCTAssertFalse(marks.isEmpty, "샘플을 줄이면서 표시를 잃었다")
            for index in marks {
                guard samples.indices.contains(index) else {
                    XCTFail("표시 \(index)가 줄인 샘플의 범위 밖이다")
                    continue
                }
                XCTAssertEqual(samples[index], source.depthSamples?[index * factor], "표시 \(index)가 다른 샘플을 가리킨다")
                XCTAssertTrue(held.contains(index * factor), "표시 \(index)가 원래 반복이 아닌 샘플(\(index * factor))을 가리킨다")
            }
            // 남은 샘플 가운데 원래 반복이던 것은 모두 표시돼 있다.
            XCTAssertEqual(marks, held.filter { $0 % factor == 0 }.map { $0 / factor })
        }
        XCTAssertEqual(reduced, subs.count, "시나리오 불성립: 샘플이 줄지 않았다")
    }

    /// 줄여도 한계를 넘어 샘플을 통째로 빼는 단계에서는 표시도 뺀다 — 표시만 남으면 없는 샘플을 가리킨다.
    /// (그 단계는 수백 개의 긴 잠수가 있어야 닿아 소스로 고정한다.)
    func testStrippingTheSamplesStripsTheMarks() throws {
        let url = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("DiveComputer/Models+CloudKit.swift")
        let src = SourceContractText.compact(try String(contentsOf: url, encoding: .utf8))
        XCTAssertTrue(src.contains("var s = sub s.depthSamples = nil s.heldSampleIndices = nil s.minHR = nil"),
                      "샘플을 뺀 사본에 반복 표시가 남는다")
        XCTAssertTrue(src.contains("s.depthSamples = stride(from: 0, to: samples.count, by: 2).map { samples[$0] } s.heldSampleIndices = sub.heldSampleIndices.map { $0.filter { $0 % 2 == 0 }.map { $0 / 2 } }"),
                      "샘플을 줄이면서 반복 표시를 남은 샘플의 index로 옮기지 않는다")
    }

    // MARK: - 동기화

    /// iCloud 사본이 승자여도 이 기기의 샘플을 되돌려 실을 때 표시가 함께 온다. 샘플 수가 같은데 표시만 없는 사본(그 키를
    /// 모르는 구버전이 올린 것)에는 이 기기의 표시를 채운다. 승자에 표시가 있으면 그대로다.
    func testSyncCarriesTheMarksWithTheSamples() throws {
        let id = UUID()
        let subID = UUID()
        var local = freediveLog([sub(samples: singleHK, held: singleHKHeld, id: subID)])
        local.id = id
        // [1] 줄인 사본(샘플 절반, 표시도 옮겨짐) — 이 기기의 샘플과 표시가 함께 돌아온다.
        var reduced = local
        reduced.freediveSubDives = [sub(samples: stride(from: 0, to: singleHK.count, by: 2).map { singleHK[$0] },
                                        held: [6, 7, 8, 9, 10], duration: Double(singleHK.count - 1), id: subID)]
        let carried = try XCTUnwrap(SyncLocalOnlyFields.carrying(into: [reduced], from: [local]).first?.freediveSubDives?.first)
        XCTAssertEqual(carried.depthSamples, singleHK)
        XCTAssertEqual(carried.heldSampleIndices, singleHKHeld, "샘플만 되돌리고 표시는 줄인 사본의 것을 남겼다 — 다른 샘플을 가리킨다")
        // [2] 구버전이 올린 사본(샘플 수는 같고 표시가 없다).
        var legacy = local
        legacy.freediveSubDives = [sub(samples: singleHK, held: nil, id: subID)]
        let filled = try XCTUnwrap(SyncLocalOnlyFields.carrying(into: [legacy], from: [local]).first?.freediveSubDives?.first)
        XCTAssertEqual(filled.heldSampleIndices, singleHKHeld, "구버전이 올린 사본이 이 기기의 표시를 지웠다")
        // [3] 승자에 표시가 있으면 그 표시다.
        var other = local
        other.freediveSubDives = [sub(samples: singleHK, held: [12, 13], id: subID)]
        let kept = try XCTUnwrap(SyncLocalOnlyFields.carrying(into: [other], from: [local]).first?.freediveSubDives?.first)
        XCTAssertEqual(kept.heldSampleIndices, [12, 13])
    }
}
