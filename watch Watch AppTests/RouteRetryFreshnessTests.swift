//
//  RouteRetryFreshnessTests.swift
//  watch Watch AppTests
//
//  v2.0 (2026-09, 전체 감사) — 저장 재시도가 '나중에 도착한' 경로·출수 GPS를 실어야 한다.
//
//  워치는 다이브 종료 ~30초 뒤에야 경로/출수 GPS를 받는다. 그 시점에 SwiftData 저장이 아직
//  재시도 큐에 있으면 updateLatestDiveRoute가 pendingSaves[idx]에 값을 얹고
//  "will persist with the retry"라는 로그까지 남긴다. 그런데 재시도 Task가 **실패 시점에 뜬
//  값 복사본**으로 attemptSave를 부르면 그 값이 레코드에 실리지 않고, 저장 성공 직후
//  removePending이 원본 항목을 지워 경로가 영구 유실된다(워치에는 CloudKit 경로가 없다).
//
//  재시도 지연은 [5, 15, 60]초 — 마지막 재시도는 누적 80초라 경로 도착(~30초) 뒤에 실행된다.
//  즉 실제로 도달하는 창이며, 로그 문구가 사실과 달랐다.
//
//  DiveLogStore는 SwiftData ModelContext를 요구하고 저장 실패를 인위로 만들 수단이 없어
//  소스 수준으로 고정한다. (⚠️ 인자 없는 헬퍼로 소스를 읽는다 — 기본값 매개변수를 테스트
//  메서드에 두면 XCTest가 조용히 건너뛸 수 있다.)
//

import XCTest
@testable import watch_Watch_App

final class RouteRetryFreshnessTests: XCTestCase {

    private func storeSource() throws -> String {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent("watch Watch App/DiveLogStore.swift"),
                          encoding: .utf8)
    }

    /// R1. 재시도는 캡처한 스냅샷이 아니라 현재 pendingSaves 항목을 써야 한다.
    func testR1_retryReReadsPendingSavesInsteadOfTheCapturedSnapshot() throws {
        let src = try storeSource()
        XCTAssertTrue(
            src.contains("let fresh = self.pendingSaves.first(where: { $0.id == pendingCopy.id }) ?? pendingCopy"),
            "재시도가 pendingSaves에서 최신 항목을 다시 읽지 않는다 — "
            + "나중에 도착한 경로·출수 GPS가 레코드에 실리지 않고 영구 유실된다")
        XCTAssertTrue(src.contains("self.attemptSave(fresh, attempt: attempt + 1)"),
                      "재시도가 최신 항목(fresh)이 아니라 다른 값으로 호출된다")
        XCTAssertFalse(src.contains("attemptSave(pendingCopy, attempt: attempt + 1)"),
                       "스냅샷으로 재시도하는 옛 경로가 남아 있다")
    }

    /// R2. 경로 stash가 pendingSaves를 실제로 갱신하는지 — 위 계약의 반대편.
    func testR2_routeIsStashedOntoThePendingEntry() throws {
        let src = try storeSource()
        for field in ["pendingSaves[idx].exitLatitude",
                      "pendingSaves[idx].exitLongitude",
                      "pendingSaves[idx].routeSamples",
                      "pendingSaves[idx].routeMetrics"] {
            XCTAssertTrue(src.contains(field),
                          "\(field) stash가 사라졌다 — 재시도가 최신 항목을 읽어도 실을 값이 없다")
        }
    }

    /// R3. enqueuePending이 같은 id를 덮어쓰지 않아야 stash가 살아남는다.
    func testR3_enqueueDoesNotClobberAStashedEntry() throws {
        let src = try storeSource()
        XCTAssertTrue(src.contains("if !pendingSaves.contains(where: { $0.id == pending.id })"),
                      "enqueuePending이 같은 id를 덮어쓰면, 실패한 시도가 재큐잉하며 "
                      + "이미 얹힌 경로·출수 GPS를 지운다")
    }

    /// R4. 재시도 지연이 경로 도착(~30초)을 넘어서는지 — 이 결함이 도달 가능한 이유.
    func testR4_retryWindowActuallyReachesPastRouteArrival() throws {
        let src = try storeSource()
        XCTAssertTrue(src.contains("retryDelays: [TimeInterval] = [5, 15, 60]"),
                      "재시도 지연이 바뀌었다 — 경로 도착 시점(~30초)과의 관계를 다시 확인할 것")
    }
}

/// v2.0 (2026-09, 전체 감사) — 다이브 단위 상태 초기화는 '직전 다이브 지연 finalize' flush **뒤**여야 한다.
///
/// performDiveStartInitialization은 재잠수 진입의 단일 choke point이고, 그 안에서
/// `vm.pendingScubaFinalize?()`가 직전 다이브의 로그를 저장한다. 그 flush보다 **앞**에서 비우는
/// 상태는 직전 다이브의 로그에 실리지 못하고 사라진다 — 마커는 메모리에만 있다가 로그 저장 시
/// 처음 영속되므로 복구 수단도 없다.
final class DiveStartResetOrderTests: XCTestCase {

    private func mainViewSource() throws -> String {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repoRoot.appendingPathComponent("watch Watch App/DiveMainView.swift"),
                          encoding: .utf8)
    }

    /// 함수 본문을 줄 배열로 — 순서 비교용.
    private func initializationBody(_ src: String) -> [String] {
        let lines = src.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { $0.contains("private func performDiveStartInitialization()") })
        else { return [] }
        var depth = 0, started = false, out: [String] = []
        for line in lines[start...] {
            out.append(line)
            depth += line.filter { $0 == "{" }.count
            if depth > 0 { started = true }
            depth -= line.filter { $0 == "}" }.count
            if started && depth == 0 { break }
        }
        return out
    }

    /// D1. 마커 초기화가 flush 뒤에 있어야 한다.
    func testD1_markersAreClearedAfterTheDeferredFinalizeFlush() throws {
        let body = initializationBody(try mainViewSource())
        XCTAssertFalse(body.isEmpty, "performDiveStartInitialization 본문을 찾지 못했다")
        guard let flush = body.firstIndex(where: { $0.contains("vm.pendingScubaFinalize?()") }),
              let clear = body.firstIndex(where: { $0.contains("vm.diveMarkers.removeAll()") })
        else { return XCTFail("flush 또는 마커 초기화를 찾지 못했다") }
        XCTAssertGreaterThan(clear, flush,
            "vm.diveMarkers.removeAll()이 pendingScubaFinalize flush보다 앞에 있다 — "
            + "flush가 저장하는 직전 다이브의 로그에 지점 표시가 nil로 들어간다(영구 유실).")
    }

    /// D2. 로그 저장이 실제로 vm.diveMarkers를 읽는지 — D1이 지키는 대상.
    func testD2_saveReadsTheMarkersItWouldLose() throws {
        let src = try mainViewSource()
        XCTAssertTrue(src.contains("markers: vm.diveMarkers.isEmpty ? nil : vm.diveMarkers"),
                      "로그 저장이 vm.diveMarkers를 읽지 않는다 — D1의 순서 계약을 재검토할 것")
    }

    /// D3. 다른 다이브 단위 리셋들도 flush 뒤에 있어야 한다(같은 부류의 재발 방지).
    func testD3_otherPerDiveResetsAlsoFollowTheFlush() throws {
        let body = initializationBody(try mainViewSource())
        guard let flush = body.firstIndex(where: { $0.contains("vm.pendingScubaFinalize?()") })
        else { return XCTFail("flush를 찾지 못했다") }
        for token in ["vm.decoWasRequiredThisDive = false",
                      "vm.estimatedGasUsedLiters = 0",
                      "vm.gfAnchorDepthM = 0"] {
            guard let idx = body.firstIndex(where: { $0.contains(token) }) else {
                return XCTFail("\(token)을 찾지 못했다")
            }
            XCTAssertGreaterThan(idx, flush,
                "\(token)이 flush보다 앞에 있다 — 직전 다이브의 로그가 초기화된 값으로 저장된다")
        }
    }
}
