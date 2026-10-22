//
//  HKDepthAcceptanceTests.swift
//  watch Watch AppTests
//
//  HealthKit 측정 하나를 수락할 때의 원시 수심(HKDepthAcceptance)을 표로 고정하고, 출시 코드(ingestHKDepth)와
//  재생 모델(DepthReplayModel)이 둘 다 이 판정의 답을 그대로 rawDepth에 쓰는지 소스로 확인한다.
//  재생 테스트의 '화면 수심 = 마지막 수락 측정'은 이 두 고정이 있어야 출시 코드에 대한 말이 된다 —
//  한쪽이 `min(rawDepth, latest)`처럼 지난 값에 묶이면 6 m 아래에서 수심이 마지막 CoreMotion 값에 멈추고,
//  수락은 계속되므로 신선도 시계도 살아 있어 SENSOR DELAY·LOST가 하나도 뜨지 않는다.
//

import XCTest
@testable import watch_Watch_App

@MainActor
final class HKDepthAcceptanceTests: XCTestCase {

    private typealias A = HKDepthAcceptance

    // MARK: - 판정 표

    func testNearZeroThresholdTable() {
        let rows: [(Double, Double)] = [(-1, 0.3), (0, 0.3), (1.0, 0.3), (2.0, 0.3), (3.0, 0.5), (5.0, 0.5),
                                        (6.0, 0.6), (7.5, 0.75), (8.0, 0.8), (20, 0.8), (40, 0.8)]
        for (anchor, expected) in rows {
            XCTAssertEqual(A.nearZeroThreshold(forAnchor: anchor), expected, accuracy: 1e-9, "anchor=\(anchor)")
        }
    }

    func testDecisionTable() {
        // (latest, anchor, cmAge, fallback, 기대)
        let rows: [(Double, Double, TimeInterval, Bool, A.Outcome)] = [
            // 한계 대역: HK가 수심이다(깊든 얕든 그대로).
            (31.0, 6.4, .infinity, true, .accept(depth: 31.0, source: .hk)),
            (6.2, 6.4, 0.5, true, .accept(depth: 6.2, source: .hk)),
            (2.0, 25.0, .infinity, true, .accept(depth: 2.0, source: .hk)),
            // 0 근처: CM 5초 안 또는 대역, 앵커 > 1 m.
            (0.4, 6.4, .infinity, true, .discardNearZero),
            (0.79, 20.0, 4.0, false, .discardNearZero),
            (0.81, 20.0, 4.0, false, .accept(depth: 0.81, source: .hk)),
            (0.2, 0.9, 1.5, false, .accept(depth: 0.2, source: .hk)),   // 앵커 ≤ 1 m는 0 근처 거부가 아니다 — 섞지 않는다
            (0.2, 5.0, 6.0, false, .accept(depth: 0.2, source: .hk)),
            // CM 1~3초 전: 호출부(keep-alive)가 이 판정에 오지 않는다. 와도 HK 측정이 수심이다(섞지 않는다).
            (7.0, 5.0, 1.5, false, .accept(depth: 7.0, source: .hk)),
            (4.0, 5.0, 1.0, false, .accept(depth: 4.0, source: .hk)),
            (4.0, 5.0, 2.0, false, .accept(depth: 4.0, source: .hk)),
            (4.0, 5.0, 2.999, false, .accept(depth: 4.0, source: .hk)),
            // CM 3초 이상 침묵: HK 그대로.
            (4.0, 5.0, 3.0, false, .accept(depth: 4.0, source: .hk)),
            (12.0, 5.0, 10.0, false, .accept(depth: 12.0, source: .hk)),
            (0.25, 0.2, 1.5, false, .accept(depth: 0.25, source: .hk)),
        ]
        for (latest, anchor, cmAge, fallback, expected) in rows {
            let got = A.decide(latest: latest, anchor: anchor, cmAge: cmAge, cmRequiresFallback: fallback)
            switch (got, expected) {
            case (.discardNearZero, .discardNearZero):
                break
            case let (.accept(d, s), .accept(ed, es)):
                XCTAssertEqual(d, ed, accuracy: 1e-9, "latest=\(latest) anchor=\(anchor) cmAge=\(cmAge) fallback=\(fallback)")
                XCTAssertEqual(s, es, "latest=\(latest) anchor=\(anchor) cmAge=\(cmAge) fallback=\(fallback)")
            default:
                XCTFail("latest=\(latest) anchor=\(anchor) cmAge=\(cmAge) fallback=\(fallback): \(got) ≠ \(expected)")
            }
        }
    }

    // '0 근처 노이즈'는 수락 판정이 버리는 값과 정확히 같다 — 깊은 수심원 경고의 'HK 수심이 왔다'가 이 함수로 그 값을 뺀다.
    // 둘이 갈라지면 버린 값이 경고를 가리거나(수심이 멈춘 채 침묵), 수락한 값이 '오지 않은 것'으로 읽힌다.
    func testNearZeroNoiseIsExactlyWhatTheDecisionDiscards() {
        var discarded = 0
        for latest in [0.0, 0.1, 0.29, 0.3, 0.31, 0.5, 0.6, 0.65, 0.66, 0.8, 0.81, 2.0, 7.2] {
            for anchor in [0.0, 0.9, 1.0, 1.01, 2.0, 3.0, 6.5, 20.0] {
                for cmAge in [0.2, 2.0, 4.99, 5.0, 60.0, TimeInterval.infinity] {
                    for fallback in [false, true] {
                        let noise = A.isNearZeroNoise(latest: latest, anchor: anchor, cmAge: cmAge, cmRequiresFallback: fallback)
                        let outcome = A.decide(latest: latest, anchor: anchor, cmAge: cmAge, cmRequiresFallback: fallback)
                        XCTAssertEqual(noise, outcome == .discardNearZero,
                                       "latest=\(latest) anchor=\(anchor) cmAge=\(cmAge) fallback=\(fallback)")
                        if noise { discarded += 1 }
                    }
                }
            }
        }
        XCTAssertGreaterThan(discarded, 50, "표가 버리는 경우를 거의 보지 않았다")
        // 권한 한계 아래에 멈춘 수심(앵커 6.5 m, CM은 수심 없는 보고)에서 0.1·0.5 m는 노이즈, 7.2 m는 수심이다.
        XCTAssertTrue(A.isNearZeroNoise(latest: 0.5, anchor: 6.5, cmAge: .infinity, cmRequiresFallback: true))
        XCTAssertFalse(A.isNearZeroNoise(latest: 7.2, anchor: 6.5, cmAge: .infinity, cmRequiresFallback: true))
    }

    // 답은 언제나 HK 측정 자신이다 — 앵커와 섞지 않고, 앵커보다 깊어지거나 측정보다 얕아지지 않는다.
    func testTheAnswerIsAlwaysTheMeasurement() {
        for latest in stride(from: 0.0, through: 40.0, by: 0.7) {
            for anchor in [0.0, 0.5, 1.2, 4.0, 6.4, 18.0, 31.0] {
                for cmAge in [0.0, 0.5, 1.0, 1.7, 2.9, 3.0, 4.9, 5.0, 30, .infinity] as [TimeInterval] {
                    for fallback in [false, true] {
                        guard case let .accept(d, s) = A.decide(latest: latest, anchor: anchor, cmAge: cmAge,
                                                               cmRequiresFallback: fallback) else { continue }
                        XCTAssertEqual(d, latest, "수심이 측정이 아니다 — latest=\(latest) anchor=\(anchor) cmAge=\(cmAge)")
                        XCTAssertEqual(s, .hk)
                    }
                }
            }
        }
    }

    // MARK: - 배선 (소스 계약)

    // 출시 코드는 판정의 답을 그대로 rawDepth에 쓴다. 지난 값과의 최대·최소, 다른 대입이 끼어들면 계약이 깨진다.
    func testIngestWritesTheDecisionToRawDepthUnchanged() throws {
        let raw = try source("watch Watch App/DiveSensorManager.swift")
        let ingest = try body(of: "func ingestHKDepth(_ readings: [HKDepthReading.Reading], via: HKDepthReading.Via) {", in: raw)
        let accept = try body(of: "private func acceptHKDepth(_ depth: Double, measuredAt: Date, now: Date) {", in: raw)
        XCTAssertTrue(accept.contains("let cmAge = now.timeIntervalSince(lastCMDepthTime) switch HKDepthAcceptance.decide(latest: depth, anchor: handoffAnchorDepth, cmAge: cmAge, cmRequiresFallback: cmSourceRequiresFallback) { case .discardNearZero: return case .accept(let acceptedDepth, let source): rawDepth = acceptedDepth currentDepthSource = source }"),
                      "HK 수락이 HKDepthAcceptance의 답을 그대로 rawDepth에 쓰지 않는다")
        XCTAssertTrue(ingest.contains("let latestDepth = latest.depth"), "판정에 넘기는 값이 가장 새 측정이 아니다")
        XCTAssertTrue(ingest.contains("acceptHKDepth(latestDepth, measuredAt: latest.measuredAt, now: now)"), "수신 경로가 가장 새 측정을 공통 수락에 넘기지 않는다")
        // rawDepth를 바꾸는 곳: 수신 경로는 고정된 CM의 keep-alive 대역 수심 하나, 수락은 위의 대입 하나다.
        let ingestWrites = ingest.components(separatedBy: "rawDepth = ").dropFirst().map { String($0.prefix(14)) }
        XCTAssertEqual(ingestWrites, ["banded current"], "ingestHKDepth의 rawDepth 대입이 바뀌었다: \(ingestWrites)")
        let acceptWrites = accept.components(separatedBy: "rawDepth = ").dropFirst().map { String($0.prefix(14)) }
        XCTAssertEqual(acceptWrites, ["acceptedDepth "], "acceptHKDepth의 rawDepth 대입이 바뀌었다: \(acceptWrites)")
        for text in [ingest, accept] {
            XCTAssertFalse(text.contains("rawDepth = min("), "수락 값을 지난 수심에 묶는다")
            XCTAssertFalse(text.contains("rawDepth = max("), "수락 값을 지난 수심에 묶는다")
        }
        XCTAssertEqual(ingest.components(separatedBy: "HKDepthAcceptance.decide(").count - 1, 0)
        XCTAssertEqual(accept.components(separatedBy: "HKDepthAcceptance.decide(").count - 1, 1)
        // 수락 값의 앵커는 원시·필터 출력 가운데 가장 깊은 값이다.
        let code = SourceContractText.compact(raw)
        XCTAssertTrue(code.contains("private var handoffAnchorDepth: Double { max(lastValidDepth, internalDepth, depth, rawDepth) }"))
    }

    // 재생 모델도 같은 판정을 부른다 — 재생 테스트의 단언이 출시 코드의 수락 값에 대한 말이 되도록.
    func testTheReplayModelUsesTheShippedDecision() throws {
        let support = try source("watch Watch AppTests/DepthSourceReplaySupport.swift")
        let hk = try body(of: "mutating func hk(depth: Double, measuredAt: Double, at t: Double) {", in: support)
        XCTAssertTrue(hk.contains("let outcome = HKDepthAcceptance.decide(latest: depth, anchor: rawDepth, cmAge: cmAge, cmRequiresFallback: cmRequiresFallback) guard case .accept(let acceptedDepth, let source) = outcome else { return }"),
                      "재생 모델이 출시 판정을 부르지 않는다")
        XCTAssertTrue(hk.contains("rawDepth = acceptedDepth"))
        XCTAssertFalse(hk.contains("rawDepth = depth"), "재생 모델이 판정을 건너뛰고 측정을 바로 쓴다 — 단언이 자기 자신을 검사한다")
        XCTAssertFalse(support.contains("func nearZeroThreshold"), "재생 모델이 0 근처 판정을 따로 들고 있다")
    }

    // MARK: - 도우미

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    // 함수 본문(4칸 들여쓴 닫는 중괄호까지)을 주석 없이 접은 것.
    private func body(of signature: String, in src: String) throws -> String {
        let a = try XCTUnwrap(src.range(of: signature), "함수를 찾지 못했다: \(signature)")
        let e = try XCTUnwrap(src.range(of: "\n    }\n", range: a.upperBound..<src.endIndex), "함수 끝을 찾지 못했다")
        return SourceContractText.compact(String(src[a.upperBound..<e.lowerBound]))
    }
}
