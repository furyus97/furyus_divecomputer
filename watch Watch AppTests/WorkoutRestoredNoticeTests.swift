//
//  WorkoutRestoredNoticeTests.swift
//  watch Watch AppTests
//
//  'Dive session restored' — 권한 한계 아래 수심원이 없다고 알린 뒤 수심이 실제로 돌아오면 한 번 알린다.
//   1. 판정(순수): 실패 토스트가 **실제로 보인 뒤에 측정된** 새 HealthKit 수심만 복구다. 토스트 전에 측정된 값(늦게 도착해도),
//      토스트가 없던 다이브의 측정은 조용하다. 워크아웃 활성은 입력이 아니다. 한 번만 알리고, 워크아웃 정지(다이브·세션 종료)는
//      기억을 지운다.
//   2. 배선: HK 측정이 **수심이 된** 자리에서만 묻는다(ingestHKDepth — 수락 판정 뒤, 그리고 한계 대역에서 CM 대신 쓰였을 때,
//      그 측정 시각으로). 0 근처라 버린 값, 더 새롭지 않아 수심이 되지 못한 값은 묻지 않는다 — 수심이 멈춘 채 '복구됨'이 뜬다.
//      워크아웃이 활성이 되는 두 자리(원장 .activate · 회수 채택)도 묻지 않는다. 기억을 세우는 곳은 깊은 수심원 경고가 토스트를
//      띄운 자리 하나다. 뷰는 증가를 보고 같은 술어로 게이트한 뒤 햅틱 하나 + 캡슐 + VoiceOver를 낸다. 실제 DiveSensorManager로도 확인한다.
//   3. 캡슐: 한 줄, 축소 없음, 탭을 받지 않음, 검정 바탕 + 파랑 헤어라인, 전체 화면 경고·종료 확인 **아래**.
//   4. 문구: 14개 언어에 있고, 워치 런타임 UIFont로 잰 폭이 한 줄 예산 안이다(em 근사 금지, 축소 없음).
//
//  워터락 코드는 건드리지 않는다 — 활성이 된 결과만 본다.
//

import XCTest
import UIKit
@testable import watch_Watch_App

final class WorkoutRestoredNoticeTests: XCTestCase {

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// 주석(줄 끝 주석 포함)을 뺀 한 줄 소스.
    private func compact(_ s: String) -> String {
        SourceContractText.compact(s)
    }

    private func slice(_ s: String, from: String, to: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: from), "시작 앵커 없음: \(from)")
        let b = try XCTUnwrap(s.range(of: to, range: a.upperBound..<s.endIndex), "끝 앵커 없음: \(to)")
        return String(s[a.upperBound..<b.lowerBound])
    }

    private func count(_ needle: String, in hay: String) -> Int {
        hay.components(separatedBy: needle).count - 1
    }

    // MARK: - 4. 문구와 폭

    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    private func localized(_ key: String, _ locale: String) throws -> String {
        let strings = try source("watch Watch App/\(locale).lproj/Localizable.strings")
        for line in strings.split(separator: "\n", omittingEmptySubsequences: false) {
            guard line.hasPrefix("\"\(key)\""), let eq = line.range(of: "= \""),
                  let end = line.range(of: "\";", options: .backwards) else { continue }
            return String(line[eq.upperBound..<end.lowerBound])
        }
        XCTFail("\(locale): \(key) 없음")
        return ""
    }

    /// 한 줄 캡슐: 아이콘 칸 + 간격 + 문구가 축소 없이 205pt 캔버스 안(좌우 바깥 여백·안쪽 패딩 포함)에 든다.
    func testCapsuleFitsOnOneLineInEveryLocale() throws {
        let font = UIFont.systemFont(ofSize: WorkoutRestoredNoticeLayout.textSize, weight: .semibold)
        let icon = UIImage(systemName: WorkoutRestoredNoticeLayout.iconName,
                           withConfiguration: UIImage.SymbolConfiguration(pointSize: WorkoutRestoredNoticeLayout.iconSize, weight: .bold))
        XCTAssertLessThanOrEqual(icon?.size.width ?? .greatestFiniteMagnitude, WorkoutRestoredNoticeLayout.iconSlot,
                                 "아이콘이 예약한 칸보다 넓다")
        var worst: (CGFloat, String) = (0, "")
        let english = try localized("toast.dive_session_restored", "en")
        for loc in locales {
            let text = try localized("toast.dive_session_restored", loc)
            XCTAssertFalse(text.isEmpty, loc)
            if loc != "en" { XCTAssertNotEqual(text, english, "\(loc): 영어를 그대로 복사했다") }
            let w = ceil((text as NSString).size(withAttributes: [.font: font]).width)
            if w > worst.0 { worst = (w, "\(loc) '\(text)'") }
            XCTAssertLessThanOrEqual(w, WorkoutRestoredNoticeLayout.maxTextWidth,
                                     "\(loc) '\(text)': \(w)pt > \(WorkoutRestoredNoticeLayout.maxTextWidth)pt — 한 줄에 들지 않는다(잘린다)")
        }
        XCTAssertGreaterThan(worst.0, 60, "측정이 아무것도 재지 않았다")
        XCTAssertGreaterThanOrEqual(WorkoutRestoredNoticeLayout.textSize, 8, "8pt 하한")
        XCTAssertEqual(WorkoutRestoredNoticeLayout.maxTextWidth + WorkoutRestoredNoticeLayout.outerInset * 2
                       + WorkoutRestoredNoticeLayout.horizontalPadding * 2 + WorkoutRestoredNoticeLayout.iconSlot
                       + WorkoutRestoredNoticeLayout.spacing, 205)
        print("RESTORED-CAPSULE worst \(worst.0)pt at \(worst.1) / budget \(WorkoutRestoredNoticeLayout.maxTextWidth)")
    }

    // MARK: - 1. 판정표

    private enum Step { case toastShown(Double), freshDepth(Double), stopped }

    /// 사건 열(시각은 초 — freshDepth는 그 측정의 측정 시각) → 각 새 HK 수심에서 알렸는가.
    private func run(_ steps: [Step]) -> [Bool] {
        var n = WorkoutRestoredNotice()
        var out: [Bool] = []
        let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
        for step in steps {
            switch step {
            case .toastShown(let t): n.noteFailureToastShown(at: t0.addingTimeInterval(t))
            case .freshDepth(let t): out.append(n.freshDepthArrived(measuredAt: t0.addingTimeInterval(t)))
            case .stopped:           n.reset()
            }
        }
        return out
    }

    func testOnlyDepthArrivingAfterTheVisibleFailureIsAnnouncedAndOnlyOnce() throws {
        let table: [(String, [Step], [Bool])] = [
            ("실패 토스트 없이 HK 수심이 흐른다", [.freshDepth(10), .freshDepth(12)], [false, false]),
            ("깊은 수심원 경고 토스트 → 그 뒤에 측정된 새 HK 수심", [.toastShown(10), .freshDepth(12)], [true]),
            ("토스트 전에 측정된 수심은 복구가 아니다", [.freshDepth(9), .toastShown(10)], [false]),
            ("토스트 전에 측정돼 늦게 도착한 수심도 아니다", [.toastShown(10), .freshDepth(7), .freshDepth(9.9)], [false, false]),
            ("토스트와 같은 순간에 측정된 수심도 아니다", [.toastShown(10), .freshDepth(10)], [false]),
            ("한 번만 — 이어지는 수심은 다시 알리지 않는다", [.toastShown(10), .freshDepth(12), .freshDepth(14)], [true, false]),
            ("실패 토스트 → 다이브 종료(정지) → 다음 다이브의 수심", [.toastShown(10), .stopped, .freshDepth(12)], [false]),
            ("같은 실패가 두 번 보여도 알림은 하나", [.toastShown(10), .toastShown(11), .freshDepth(12), .freshDepth(13)], [true, false]),
            ("두 번째 토스트 뒤에는 그 뒤의 수심만", [.toastShown(10), .toastShown(20), .freshDepth(15), .freshDepth(21)], [false, true]),
            ("복구 뒤 다시 실패 토스트 → 다시 복구", [.toastShown(10), .freshDepth(12), .toastShown(20), .freshDepth(22)], [true, true]),
        ]
        for (name, steps, expected) in table {
            XCTAssertEqual(run(steps), expected, name)
        }
        // 워크아웃이 활성이 됐다는 사실을 받는 입력 자체가 없다(종전 workoutBecameActive()).
        let src = compact(try source("watch Watch App/WorkoutRestoredNotice.swift"))
        XCTAssertFalse(src.contains("func workoutBecameActive("), "워크아웃 활성이 다시 복구의 입력이 됐다")
    }

    // MARK: - 2. 배선

    func testTheSensorManagerAnnouncesOnlyWhenFreshHealthKitDepthArrives() throws {
        let src = try source("watch Watch App/DiveSensorManager.swift")
        let code = compact(src)
        // 묻는 자리는 HK 측정이 수심이 된 세 곳이다(선언 1 + 호출 3): 수락 판정을 지난 뒤, 한계 대역의 keep-alive가 CM 대신
        // HK 값을 썼을 때, 그리고 CM 측정을 받는 자리에서 대역 수심이 HK 값이 됐을 때. 워크아웃이 활성이 되는 자리는 묻지 않는다.
        XCTAssertEqual(count("noteFreshHKDepthForRestoredNotice(", in: code), 4, "선언 1 + 호출 3이 아니다")
        XCTAssertTrue(code.contains("recordAcceptedDepthSample(measuredAt: update.measuredAt) setDepthAvailability(.available) if currentDepthSource == .hk { noteFreshHKDepthForRestoredNotice(measuredAt: latestHKMeasurementTime) } }"),
                      "CM 측정을 받는 자리가 대역 수심이 HK 값이 됐을 때 '복구됨'을 묻지 않는다(또는 CM 값일 때도 묻는다)")
        XCTAssertEqual(count("workoutRestoredNotice.freshDepthArrived(measuredAt:", in: code), 1)
        XCTAssertFalse(code.contains("noteWorkoutBecameActive"), "워크아웃 활성이 다시 '복구됨'을 묻는다")
        let ingest = try slice(code, from: "func ingestHKDepth(_ readings: [HKDepthReading.Reading], via: HKDepthReading.Via) {",
                               to: "func updateDepthFromSubmersion(_ update: CMDepthMeasurementUpdate) {")
        let guardAge = try XCTUnwrap(ingest.range(of: "guard sampleAge <= DiveThresholds.hkDepthMaxSampleAge else { return }"))
        let decide = try XCTUnwrap(ingest.range(of: "switch HKDepthAcceptance.decide("))
        let asks = try XCTUnwrap(ingest.range(of: "recordAcceptedDepthSample(measuredAt: measuredAt, freshnessAt: freshnessStamp) setDepthAvailability(.available) noteFreshHKDepthForRestoredNotice(measuredAt: measuredAt) }"),
                                 "수락한 HK 측정이 그 측정 시각으로 복구 판정을 묻지 않는다(수신 시각이면 토스트 전에 측정된 늦은 값이 '복구'가 된다)")
        XCTAssertLessThan(guardAge.lowerBound, asks.lowerBound, "측정 나이 가드(20 s) 밖의 묵은 측정이 '복구'가 된다")
        XCTAssertLessThan(decide.lowerBound, asks.lowerBound, "수락 판정 앞에서 묻는다 — 0 근처라 버린 값이 멈춘 수심 위에 '복구됨'을 띄운다")
        let beforeDecide = String(ingest[..<decide.lowerBound])
        XCTAssertEqual(count("noteFreshHKDepthForRestoredNotice(", in: beforeDecide), 1, "수락 판정 앞에서 묻는 곳은 대역 keep-alive 하나다")
        XCTAssertTrue(beforeDecide.contains("currentDepthSource = banded > cmDepth ? .hk : .cm if banded > cmDepth { noteFreshHKDepthForRestoredNotice(measuredAt: latestHKMeasurementTime) sparseAscentRate.noteHKOwnsDepth() } } return }"),
                      "대역 keep-alive가 HK 값을 수심으로 쓰지 않았는데도 '복구됨'을 묻는다")
        let beginOK = try slice(code, from: "guard decision == .activate else { return }", to: "diveLog(\"✅ Workout session started")
        XCTAssertFalse(beginOK.contains("workoutRestored"), "원장 .activate가 복구 신호를 올린다 — 수심이 오지 않아도 '복구됨'")
        let adopt = try slice(code, from: "private func adoptRecoveredWorkout(", to: "diveLog(\"♻️ Adopted a recovered workout session")
        XCTAssertFalse(adopt.contains("workoutRestored"), "회수 채택이 복구 신호를 올린다 — 수심이 오지 않아도 '복구됨'")
        // 판정이 참일 때만 신호를 올린다.
        let fn = try slice(code, from: "private func noteFreshHKDepthForRestoredNotice(measuredAt: Date) {",
                           to: "private func finishWorkoutStartCallbacks(")
        XCTAssertTrue(fn.hasPrefix(" guard workoutRestoredNotice.freshDepthArrived(measuredAt: measuredAt) else { return } workoutRestoredNoticeCount &+= 1"),
                      "판정 없이 신호를 올린다 — 실패 토스트 전의 수심도 '복구'로 알린다")
        XCTAssertEqual(count("workoutRestoredNoticeCount &+= 1", in: code), 1, "복구 신호를 올리는 자리가 늘었다")
        // 정지는 기억을 지운다(앞 다이브의 실패가 다음 다이브로 넘어가지 않게).
        let stop = try slice(code, from: "func stopDiveWorkout(file: String = #fileID, line: Int = #line, completion: (() -> Void)? = nil) {",
                             to: "if let session = workoutSession { session.end()")
        XCTAssertTrue(stop.contains("workoutRestoredNotice.reset()"), "워크아웃 정지가 실패 기억을 지우지 않는다")
        // 기억을 세우는 곳은 공개 진입점 하나뿐이다.
        XCTAssertEqual(count("workoutRestoredNotice.noteFailureToastShown(at: Date())", in: code), 1)
        XCTAssertTrue(code.contains("@Published private(set) var workoutRestoredNoticeCount = 0"))
    }

    // 실제 DiveSensorManager: 토스트 뒤에 측정된 새 HK 수심만 신호를 올린다. 같은 측정의 재배달, 토스트 전에 측정된 수심
    // (토스트 뒤에 도착해도)은 올리지 않는다. 측정 나이 가드(20 s) 뒤에서만 묻는 것은 위 배선 계약이 고정한다.
    @MainActor
    private func makeSensorManager(_ defaults: UserDefaults) -> DiveSensorManager {
        let sm = DiveSensorManager()
        sm.depthDiagnosticsDefaults = defaults
        sm.setDiveActive(true)
        return sm
    }

    @MainActor
    private func ingest(_ sm: DiveSensorManager, _ depth: Double, measuredAt: Date) {
        let reading = HKDepthReading.builderReading(mostRecentMeters: depth, intervalEnd: measuredAt)!
        sm.ingestHKDepth([reading], via: .builder)
    }

    @MainActor
    func testTheRealSensorManagerRaisesTheSignalOnlyForFreshDepthAfterTheToast() async throws {
        let suiteName = "WorkoutRestoredNoticeTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // 토스트 전에 받은 수심, 그 측정의 재배달 — 조용하다.
        let sm = makeSensorManager(defaults)
        let before = Date().addingTimeInterval(-3)
        ingest(sm, 8.0, measuredAt: before)
        XCTAssertEqual(sm.workoutRestoredNoticeCount, 0, "실패 토스트 없이 흐르는 수심이 '복구됨'을 올렸다")
        let toastAt = Date()
        sm.noteWorkoutFailureToastShown()
        try await Task.sleep(nanoseconds: 20_000_000)
        ingest(sm, 8.0, measuredAt: before)
        XCTAssertEqual(sm.workoutRestoredNoticeCount, 0, "토스트 전에 받은 측정의 재배달이 '복구됨'을 올렸다")
        // 토스트 전에 측정돼 토스트 뒤에 처음 도착한 새 측정 — 지금 흐르는 수심의 증거가 아니다.
        ingest(sm, 8.3, measuredAt: toastAt.addingTimeInterval(-1))
        XCTAssertEqual(sm.workoutRestoredNoticeCount, 0, "토스트 전에 측정된 늦은 값이 '복구됨'을 올렸다")
        // 토스트 뒤에 측정된 새 수심 — 한 번 알린다.
        ingest(sm, 8.6, measuredAt: Date().addingTimeInterval(-0.005))
        XCTAssertEqual(sm.workoutRestoredNoticeCount, 1, "토스트 뒤에 측정된 새 HK 수심이 '복구됨'을 올리지 않았다")
        ingest(sm, 8.7, measuredAt: Date())
        XCTAssertEqual(sm.workoutRestoredNoticeCount, 1, "복구를 두 번 알렸다")
        sm.setDiveActive(false)
    }

    // 실제 DiveSensorManager: CM이 6.5 m까지 준 뒤 한계 밖(수심 없는 보고)이 되고 수심이 멈춘다. 토스트 뒤에 측정된 HK 값이
    // 0 근처(CM→HK 전환의 노이즈 — 수락 판정이 버린다)면 수심은 그대로 멈춰 있다: '복구됨'을 알리지 않고 기억을 남겨,
    // 그 뒤 실제로 수심이 된 측정에서 한 번 알린다.
    @MainActor
    func testADiscardedNearZeroSampleDoesNotAnnounceRestoredOverAFrozenDepth() async throws {
        let suiteName = "WorkoutRestoredNoticeTests.nearZero.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        for state in [CMDepthLimitState.sensorDepthError, .pastMaxDepth] {
            let sm = makeSensorManager(defaults)
            let base = Date().addingTimeInterval(-12)
            for (i, depth) in [3.0, 4.2, 5.4, 6.5].enumerated() {
                sm.updateDepthFromSubmersion(CMDepthMeasurementUpdate(depthMeters: depth, state: .submergedDeep, maximumDepthMeters: 6,
                                                                      measuredAt: base.addingTimeInterval(Double(i))))
            }
            sm.updateDepthFromSubmersion(CMDepthMeasurementUpdate(depthMeters: nil, state: state, maximumDepthMeters: 6,
                                                                  measuredAt: base.addingTimeInterval(4)))
            XCTAssertEqual(sm.rawDepth, 6.5, accuracy: 1e-9, "\(state): 시나리오 불성립")
            sm.noteWorkoutFailureToastShown()
            try await Task.sleep(nanoseconds: 20_000_000)
            for nearZero in [0.1, 0.5] {
                ingest(sm, nearZero, measuredAt: Date().addingTimeInterval(-0.005))
                XCTAssertEqual(sm.rawDepth, 6.5, accuracy: 1e-9, "\(state): 0 근처 HK 값(\(nearZero) m)이 수심이 됐다")
                XCTAssertEqual(sm.workoutRestoredNoticeCount, 0,
                               "\(state): 버린 값(\(nearZero) m)이 '복구됨'을 올렸다 — 수심은 6.5 m에 멈춰 있다")
            }
            ingest(sm, 7.2, measuredAt: Date().addingTimeInterval(-0.001))
            XCTAssertEqual(sm.rawDepth, 7.2, accuracy: 1e-9, "\(state): 실제 측정이 수심이 되지 않았다")
            XCTAssertEqual(sm.workoutRestoredNoticeCount, 1, "\(state): 수심이 실제로 돌아왔는데 '복구됨'이 없다 — 버린 값이 기억을 썼다")
            ingest(sm, 7.4, measuredAt: Date())
            XCTAssertEqual(sm.workoutRestoredNoticeCount, 1)
            sm.setDiveActive(false)
        }
    }

    // 실제 DiveSensorManager: 한계 대역에서 CM이 방금 값을 줬을 때(keep-alive) 들어온 HK 값은, 대역 수심이 그 값이 됐을 때만
    // 복구다. CM보다 얕거나 한 주기 넘게 낡은 HK는 수심이 되지 않는다.
    @MainActor
    func testTheBandKeepAliveAnnouncesOnlyWhenTheHealthKitValueBecomesTheDepth() async throws {
        let suiteName = "WorkoutRestoredNoticeTests.band.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let sm = makeSensorManager(defaults)
        sm.noteWorkoutFailureToastShown()
        try await Task.sleep(nanoseconds: 20_000_000)
        func cm(_ depth: Double) {
            sm.updateDepthFromSubmersion(CMDepthMeasurementUpdate(depthMeters: depth, state: .approachingMaxDepth,
                                                                  maximumDepthMeters: 6, measuredAt: Date()))
        }
        cm(5.9)
        ingest(sm, 5.6, measuredAt: Date())      // CM보다 얕다 — 수심은 CM 그대로
        XCTAssertEqual(sm.rawDepth, 5.9, accuracy: 1e-9)
        XCTAssertEqual(sm.workoutRestoredNoticeCount, 0, "수심이 되지 못한 HK 값이 '복구됨'을 올렸다")
        cm(5.95)
        XCTAssertEqual(sm.workoutRestoredNoticeCount, 0, "CM 값이 수심인데 CM 측정이 '복구됨'을 올렸다")
        ingest(sm, 6.2, measuredAt: Date())      // CM보다 새롭고 더 깊지만 CM이 살아 있다 — CM 값이 수심이다
        XCTAssertEqual(sm.rawDepth, 5.95, accuracy: 1e-9, "살아 있는 CM 옆의 HK가 수심이 됐다")
        XCTAssertEqual(sm.workoutRestoredNoticeCount, 0, "수심이 되지 못한 HK 값이 '복구됨'을 올렸다")
        sm.setDiveActive(false)

        // 한계에 고정된 CM 값(같은 값 셋) 옆에서는 측정 5 s 안의 더 깊은 HK가 수심이 된다 — 그때 '복구됨'.
        let pinned = makeSensorManager(defaults)
        pinned.noteWorkoutFailureToastShown()
        try await Task.sleep(nanoseconds: 20_000_000)
        let base = Date()
        for i in 0..<3 {
            pinned.updateDepthFromSubmersion(CMDepthMeasurementUpdate(depthMeters: 6.0, state: .pastMaxDepth, maximumDepthMeters: 6.0,
                                                                      measuredAt: base.addingTimeInterval(Double(i) - 2.05)))
        }
        ingest(pinned, 6.4, measuredAt: Date())
        XCTAssertEqual(pinned.rawDepth, 6.4, accuracy: 1e-9, "시나리오 불성립: 고정된 CM 값이 더 깊은 HK에 양보하지 않았다")
        XCTAssertEqual(pinned.workoutRestoredNoticeCount, 1, "고정된 CM 대신 수심이 된 HK 값이 '복구됨'을 올리지 않았다")
        pinned.setDiveActive(false)

        // CM이 수심 없는 보고로 멈추면, 마지막 수락 뒤에 잰 HK(살아 있는 CM 옆이라 수심이 되지 못했던 값)가 그때 수심이 된다 — 그때 '복구됨'.
        let late = makeSensorManager(defaults)
        late.noteWorkoutFailureToastShown()
        try await Task.sleep(nanoseconds: 20_000_000)
        let afterToast = Date()
        late.updateDepthFromSubmersion(CMDepthMeasurementUpdate(depthMeters: 5.9, state: .approachingMaxDepth, maximumDepthMeters: 6,
                                                                measuredAt: afterToast.addingTimeInterval(-0.4)))
        ingest(late, 6.3, measuredAt: Date())     // 토스트 뒤에 측정됐고 마지막 CM 측정보다 새롭고 더 깊다 — CM이 살아 있어 수심이 되지 못한다
        XCTAssertEqual(late.rawDepth, 5.9, accuracy: 1e-9, "시나리오 불성립")
        XCTAssertEqual(late.workoutRestoredNoticeCount, 0, "수심이 되지 못한 HK 값이 '복구됨'을 올렸다")
        late.updateDepthFromSubmersion(CMDepthMeasurementUpdate(depthMeters: nil, state: .sensorDepthError, maximumDepthMeters: 6,
                                                                measuredAt: afterToast))
        XCTAssertEqual(late.rawDepth, 6.3, accuracy: 1e-9, "CM이 멈췄는데 더 새 HK 측정이 수심이 되지 않았다")
        XCTAssertEqual(late.workoutRestoredNoticeCount, 1, "CM이 멈춘 뒤 수심이 된 HK 값이 '복구됨'을 올리지 않았다")
        late.setDiveActive(false)
    }

    // 기억을 세우는 곳은 깊은 수심원 경고가 토스트를 띄운 자리 하나다. 시작 시리즈 실패 관찰자는 토스트를 띄우지 않으므로 세우지 않는다.
    func testOnlyTheShownFailureToastArmsTheNotice() throws {
        let code = compact(try source("watch Watch App/DiveMainView.swift"))
        let observer = try slice(code, from: ".onChange(of: sessionController.workoutStartupFailed) { _, failed in",
                                 to: ".onChange(of: sensorManager.workoutRestoredNoticeCount)")
        XCTAssertFalse(observer.contains("noteWorkoutFailureToastShown()"), "토스트가 없는 시작 실패가 복구 기억을 세운다")
        XCTAssertTrue(observer.contains(".onChange(of: sensorManager.deepSourceWarningCount) { _, _ in presentDeepSourceWarning() }"))
        let present = try slice(code, from: "private func presentDeepSourceWarning() {", to: "private var deepSourceWarningDiveContext:")
        let toast = try XCTUnwrap(present.range(of: "showBlockToast(workoutFailureToastText)"))
        let arm = try XCTUnwrap(present.range(of: "sensorManager.noteWorkoutFailureToastShown()"), "토스트 자리가 기억을 세우지 않는다")
        XCTAssertLessThan(toast.lowerBound, arm.lowerBound, "토스트를 띄우기 전에 기억을 세운다")
        XCTAssertEqual(count("noteWorkoutFailureToastShown()", in: code), 1)
        // 캡슐의 술어는 종전 그대로다(세션이 끝난 뒤에는 알리지 않는다).
        XCTAssertTrue(code.contains("private var workoutDepthSessionActive: Bool { effectiveDiveMode == .scuba ? (isDiving || isReadyMode) : (freediveSessionActive && (freediveSessionDiscipline.usesDepthSensor || freediveDepthCaptureEnabled)) }"),
                      "복구 캡슐의 술어가 바뀌었다")
        // 캡슐이 거두는 토스트 문장은 토스트 자리가 띄우는 문장과 같은 식이다.
        // 6 m는 문장 안의 값이라 '6 m' / '20 ft'(공백 있음)다 — 이웃 토스트·심사 노트·너비 시험과 같은 AlarmDepthText.phrase(2.2.2 리뷰: 종전 `6m`은 노트가 인용한 글자와 달랐다).
        XCTAssertTrue(code.contains("private var workoutFailureToastText: String { String(format: \"toast.workout_unavailable_depth_fmt\".localized, AlarmDepthText.phrase(meters: 6.0, unit: settingsManager.settings.depthUnit)) }"))
        XCTAssertFalse(code.contains("\"\\(depthStr(6.0))\\(depthSymbol)\""), "토스트 문장이 다시 공백 없는 '6m'을 만든다")
    }

    func testTheViewAnnouncesWithOneHapticBehindTheSamePredicate() throws {
        let code = compact(try source("watch Watch App/DiveMainView.swift"))
        XCTAssertTrue(code.contains(".onChange(of: sensorManager.workoutRestoredNoticeCount) { _, _ in presentWorkoutRestoredNotice() }"))
        let fn = try slice(code, from: "private func presentWorkoutRestoredNotice() {", to: "private var workoutFailureToastText: String {")
        XCTAssertTrue(fn.hasPrefix(" guard workoutDepthSessionActive else {"), "세션이 끝난 뒤에도 알린다")
        XCTAssertEqual(count("haptic:", in: fn), 1, "햅틱은 하나다")
        XCTAssertTrue(fn.contains("haptic: .success"))
        XCTAssertFalse(fn.contains("play(") || fn.contains("playHaptic("), "두 번째 햅틱")
        XCTAssertTrue(fn.contains("AccessibilityNotification.Announcement(\"toast.dive_session_restored\".localized).post()"))
        XCTAssertTrue(fn.contains("if blockReasonToast == workoutFailureToastText { blockReasonToast = nil }"),
                      "'백업을 쓰라' 토스트와 '복구됨' 캡슐이 함께 보일 수 있다")
        XCTAssertTrue(fn.contains("DispatchQueue.main.asyncAfter(deadline: .now() + WorkoutRestoredNoticeLayout.displaySeconds)"))
        XCTAssertEqual(WorkoutRestoredNoticeLayout.displaySeconds, 3)
    }

    // MARK: - 3. 캡슐

    func testCapsuleIsOneLineUnscaledNeverTakesTapsAndIsNotAGreenTile() throws {
        let s = compact(try source("watch Watch App/WorkoutRestoredNotice.swift"))
        let view = try slice(s, from: "struct WorkoutRestoredCapsule: View {", to: "struct WorkoutRestoredOverlay: ViewModifier {")
        XCTAssertTrue(view.contains("Text(\"toast.dive_session_restored\".localized)"))
        XCTAssertTrue(view.contains(".lineLimit(1) .fixedSize()"), "한 줄 고정·폭 고정")
        XCTAssertFalse(s.contains("minimumScaleFactor"), "축소 금지 — 폭은 로케일 실측이 보장한다")
        XCTAssertTrue(view.contains(".background(Capsule().fill(Color.black))"), "채운 색 타일 금지 — 페이지와 같은 검정")
        XCTAssertTrue(view.contains(".overlay(Capsule().stroke(DiveColors.v5ReferenceBlue, lineWidth: 1))"))
        XCTAssertFalse(s.lowercased().contains("green") || s.contains("figmaGreen"), "초록 '성공' 표현 금지(오너 결정 §1·§6)")
        let overlay = try slice(s, from: "struct WorkoutRestoredOverlay: ViewModifier {", to: "#endif")
        XCTAssertTrue(overlay.contains(".allowsHitTesting(false)"), "캡슐이 아래 컨트롤의 탭을 삼키면 안 된다")
        XCTAssertTrue(overlay.contains(".padding(.bottom, WorkoutRestoredNoticeLayout.bottomInset)"))
        XCTAssertFalse(s.contains(".alert(") || s.contains(".sheet(") || s.contains("fullScreenCover"), "모달 금지")
        XCTAssertEqual(WorkoutRestoredNoticeLayout.bottomInset, FreediveAlertCueLayout.bottomInset, "프리다이브 정보 배너와 같은 아래 밴드")
    }

    /// 체인 순서: 캡슐은 전체 화면 'NO DEPTH SENSOR'와 종료 확인보다 **먼저** 붙는다 — 그것들이 캡슐을 덮는다.
    func testCapsuleIsAttachedBelowTheFullScreenWarningsAndTheEndPrompt() throws {
        let s = compact(try source("watch Watch App/DiveMainView.swift"))
        let capsule = try XCTUnwrap(s.range(of: ".modifier(WorkoutRestoredOverlay(isVisible: workoutRestoredVisible))"), "캡슐 모디파이어 없음").lowerBound
        let ready = try XCTUnwrap(s.range(of: "if isReadyMode && !isDiving { readyModeOverlayView")).lowerBound
        let noDepth = try XCTUnwrap(s.range(of: "if sensorManager.depthAvailability.isUnavailable, depthUnavailableWarningApplies, !showDiveEndConfirmation { transientDepthUnavailableView }")).lowerBound
        let endPrompt = try XCTUnwrap(s.range(of: "if effectiveDiveMode == .freedive, showFreediveEndPrompt { freediveEndPromptOverlay")).lowerBound
        XCTAssertLessThan(ready, capsule, "캡슐은 Ready 오버레이 위에 보인다(Ready 중 복구)")
        XCTAssertLessThan(capsule, noDepth, "전체 화면 NO DEPTH SENSOR가 캡슐을 덮어야 한다")
        XCTAssertLessThan(capsule, endPrompt)
        XCTAssertEqual(count(".modifier(WorkoutRestoredOverlay(", in: s), 1)
    }
}
