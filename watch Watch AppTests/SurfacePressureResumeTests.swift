//
//  SurfacePressureResumeTests.swift
//  watch Watch AppTests
//
//  v2.0.1 (2026-09 감사) — 수중 재부팅 재개가 '미확정' 수면 기압 표시를 물려받아야 한다.
//
//  [결함] 시작 스냅샷은 측정이 없으면 pAtm을 1.0으로 폴백하고 vm.surfacePressureIsProvisional을
//  세운다(AltitudePressureAdoptionTests가 고정). 그런데 영속되는 것은 bar뿐이라, 수중 재부팅
//  재개(sc.onDiveResume)는 값만 되살리고 '아직 실측이 아니다'라는 사실은 잃었다. 새 프로세스의
//  DiveViewModel 기본값은 false이므로 adoptDeferredSurfacePressureIfNeeded()의 첫 가드가
//  남은 다이브 내내 return한다 — 새 DiveSensorManager가 CM에서 0.79 bar를 받아도 채택되지 않는다.
//
//  왜 비보수인가: DecoEngine은 천장을 (ceilBar - pAtm) * 10 으로 환산하고 requiredAmbient를
//  pAtm으로 바닥 친다. 해발 2,000 m(0.79 bar)에서 pAtm 1.0을 쥐고 있으면 같은 조직 부하에 대해
//  천장이 2.1 m 얕게 보고되고 NDL이 길어진다 — 부상 방향이다.
//
//  이 파일이 고정하는 것:
//   R1 새 키가 DiveSessionStore(세션 키 단일 소스)에 있다 → 원격 wipe·최초 실행 퍼지에 자동 포함.
//   R2 접근자와 키가 어긋나지 않는다.
//   R3 시작 스냅샷이 bar와 **함께** 미확정 여부를 영속한다.
//   R4 재개가 bar 옆에서 미확정 표시를 복원한다(무조건 true도, 무조건 false도 아니다).
//   R5 채택이 영속본도 내린다.
//   R6 다이브 종료가 영속본을 정리한다.
//

import XCTest
@testable import watch_Watch_App

final class SurfacePressureResumeTests: XCTestCase {

    // MARK: - 헬퍼 (XCTest는 인자 있는 test 메서드를 조용히 건너뛴다 — #filePath는 반드시 헬퍼에)

    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// 주석 줄을 지우고 공백을 1칸으로 접는다 — 인접성 검사를 서식 변화에 둔감하게.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func slice(_ src: String, from: String, to: String) throws -> String {
        let a = try XCTUnwrap(src.range(of: from), "구간 시작 마커를 찾지 못했다: \(from)")
        let b = try XCTUnwrap(src.range(of: to, range: a.upperBound..<src.endIndex),
                              "구간 끝 마커를 찾지 못했다: \(to)")
        return String(src[a.upperBound..<b.lowerBound])
    }

    // MARK: - R1 단일 소스

    func testProvisionalKeyIsDeclaredInTheSessionKeySingleSource() {
        let all = DiveSessionStore.allKeyStrings
        XCTAssertTrue(all.contains("diveSession.surfacePressureProvisional"),
                      """
                      미확정 표시 키가 DiveSessionStore.Key에 없다. 이 열거형이 원격 wipe와 최초 실행 \
                      퍼지 목록을 만드는 단일 소스이므로, 여기 없는 키는 영속해도 지워지지 않는다 — \
                      손으로 나열하던 시절 이 저장소에서 이미 세 번 터진 부류다.
                      """)
        XCTAssertEqual(Set(all).count, all.count, "중복된 세션 키가 생겼다")
    }

    // MARK: - R2 접근자와 키의 일치

    func testStoreAccessorReadsAndWritesTheDeclaredKey() throws {
        let src = compact(try source("watch Watch App/DiveSessionStore.swift"))
        XCTAssertTrue(src.contains("case surfacePressureProvisional = \"diveSession.surfacePressureProvisional\""),
                      "키 선언이 없거나 문자열이 다르다")
        XCTAssertTrue(src.contains("static var surfacePressureProvisional: Bool { "
                                   + "get { defaults.bool(forKey: Key.surfacePressureProvisional.rawValue) } "
                                   + "set { defaults.set(newValue, forKey: Key.surfacePressureProvisional.rawValue) } }"),
                      """
                      접근자가 자기 키를 읽고 쓰지 않는다 — 접근자와 키가 어긋나면 값이 조용히 사라지고, \
                      재개는 늘 false를 읽어 결함이 그대로 살아난다.
                      """)
    }

    // MARK: - R3 시작 스냅샷 영속

    func testDiveStartPersistsTheProvisionalFlagBesideTheBar() throws {
        let src = try source("watch Watch App/DiveMainView.swift")
        let block = compact(try slice(src,
                                      from: "if let measuredBar = sensorManager.latestSurfacePressureBar, (0.6...1.1).contains(measuredBar) {",
                                      to: "if isDiagnosticLoggingEnabled {"))
        XCTAssertTrue(block.contains("UserDefaults.standard.set(diveSurfacePressureBar, forKey: \"diveSession.surfacePressureBar\") "
                                     + "DiveSessionStore.surfacePressureProvisional = vm.surfacePressureIsProvisional"),
                      """
                      시작 스냅샷이 bar만 영속하고 '미확정' 여부는 영속하지 않는다 — 수중 재부팅 재개가 \
                      복원할 것이 없어, 측정 없이 1.0으로 시작한 고도 다이브가 재부팅 이후 내내 \
                      pAtm 1.0으로 굳는다(천장 2.1 m 얕음·NDL 길어짐 = 부상 방향).
                      """)
    }

    // MARK: - R4 재개 복원

    func testUnderwaterResumeRestoresTheProvisionalFlag() throws {
        let src = try source("watch Watch App/DiveMainView.swift")
        let resume = compact(try slice(src,
                                       from: "sc.onDiveResume = { [self] elapsedSeconds in",
                                       to: "sc.onDiveEnd = { [self] in"))
        XCTAssertTrue(resume.contains("diveSurfacePressureBar = min(savedSurfaceBar, 1.0)"),
                      "재개가 수면 기압 bar를 복원하지 않는다 — 이 테스트의 전제가 깨졌다")
        XCTAssertTrue(resume.contains("vm.surfacePressureIsProvisional = DiveSessionStore.surfacePressureProvisional"),
                      """
                      재개가 '미확정' 표시를 복원하지 않는다. bar만 되살리면 새 프로세스의 기본값 false가 \
                      adoptDeferredSurfacePressureIfNeeded()의 첫 가드를 남은 다이브 내내 막아, \
                      새 DiveSensorManager가 CM에서 받은 0.79 bar가 영영 채택되지 않는다.
                      """)
        XCTAssertFalse(resume.contains("vm.surfacePressureIsProvisional = true"),
                       "재개가 미확정을 무조건 true로 세운다 — 실측으로 확정했던 다이브의 pAtm까지 다시 건드린다")
    }

    // MARK: - R5 채택이 영속본도 내린다

    func testAdoptionAlsoClearsThePersistedFlag() throws {
        let src = try source("watch Watch App/DiveMainView.swift")
        let fn = compact(try slice(src,
                                   from: "private func adoptDeferredSurfacePressureIfNeeded() {",
                                   to: "private func noteScubaOsWaterLock("))
        XCTAssertTrue(fn.contains("vm.surfacePressureIsProvisional = false DiveSessionStore.surfacePressureProvisional = false"),
                      """
                      채택(또는 유효 측정 확인) 후 영속본을 내리지 않는다 — 재부팅 재개가 이미 확정된 \
                      pAtm을 다시 '미확정'으로 되살려 매 틱 채택을 재시도한다.
                      """)
    }

    // MARK: - R6 종료 정리

    func testDiveEndClearsThePersistedFlagWithTheBar() throws {
        let src = compact(try source("watch Watch App/DiveMainView.swift"))
        XCTAssertTrue(src.contains("UserDefaults.standard.removeObject(forKey: \"diveSession.surfacePressureBar\") "
                                   + "DiveSessionStore.surfacePressureProvisional = false"),
                      """
                      다이브 종료가 bar만 지우고 미확정 표시를 남긴다 — 다음 다이브의 복구 재개가 \
                      '이전 다이브'의 미확정을 물려받는다(decoWasRequired·gfAnchorDepthM에서 이미 \
                      문서화된 잔존 부류).
                      """)
    }
}
