//
//  SensorWarningScopeTests.swift
//  watch Watch AppTests
//
//  센서 경고가 **뜨는 조건의 구조**를 고정한다 — 개별 증상이 아니라.
//
//   [B] 수심 가용성은 한 축이다: 마지막으로 수락한 측정의 나이(DepthAvailabilityPolicy).
//       HK 배달 주기·핸드오프 유예·워크아웃 상태는 판정에 들어가지 않는다.
//       통합 신선도 시계는 수심을 실제로 갱신한 샘플만 찍는다. CM이 방금 값을 줬으면 HK는 스트림 생존만 남기고,
//       한계 대역(5.4–6.6 m)에서는 CM을 따르되 방금 측정된 더 깊은 HK만 반영한다.
//   [A] 물 밖 증거: CM의 능동 .notSubmerged + 수면대 수심. 워치독은 물 밖에서 재무장하지 않고, 리더 재실행은 펌프가 한다.
//   [C] 오버레이와 .failure 햅틱은 같은 술어를 쓰고, 햅틱은 사유 변경·30 s 재진입에 다시 울리지 않는다.
//   [E] 프리다이브 수심 기록은 수심 하드웨어(울트라)가 있을 때만 — STA·비-울트라 DYN에 경고가 뜨지 않는다.
//   [F] Ready(.armed)는 정상 잠김 상태다 — 손목을 올릴 때마다 수심 파이프라인이 리셋되지 않는다.
//
//  어느 계약도 '경고를 끄는' 방향이 아니다. 각 소스 계약이 안전 쪽 조건을 함께 고정한다.
//

import XCTest
@testable import watch_Watch_App

final class SensorWarningScopeTests: XCTestCase {

    // MARK: - 소스 도우미

    private func source(_ name: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("watch Watch App").appendingPathComponent(name),
                          encoding: .utf8)
    }

    /// 주석(줄 끝 주석 포함)을 걷어내고 공백을 한 칸으로 — 줄바꿈·들여쓰기 변화에 흔들리지 않는 계약 비교용.
    private func compact(_ s: String) -> String {
        SourceContractText.compact(s)
    }

    private func body(of signature: String, in src: String) -> String? {
        guard let a = src.range(of: signature),
              let e = src.range(of: "\n    }\n", range: a.upperBound..<src.endIndex) else { return nil }
        return String(src[a.lowerBound..<e.upperBound])
    }

    // MARK: - [B] 수락과 신선도 시계 (소스 계약)

    func testAcceptanceIsMonotonicAndDuplicatesOnlyMarkLiveness() throws {
        let src = try source("DiveSensorManager.swift")
        XCTAssertFalse(compact(src).contains("guard sampleAge <= hkLiveSampleMaxAge"),
                       """
                       나이 기반 수락 가드가 돌아왔다. 6 m 아래에서는 수심이 전부 HK 샘플로 오므로, 늦게 온 샘플을 \
                       버리면 화면에는 그보다 **더 오래된** 값이 남는다 — 정확도는 그대로인데 다음 수락까지의 공백만 길어진다.
                       """)
        XCTAssertTrue(compact(src).contains("guard sampleAge <= DiveThresholds.hkDepthMaxSampleAge else { return }"),
                      "20 s 하드 가드가 사라졌다 — 이전 다이브·세그먼트 샘플이 현재 수심으로 채택된다")
        let code = SourceContractText.stripComments(src)
        guard let g = code.range(of: "guard latest.measuredAt > latestAcceptedDepthSampleTime else {"),
              let e = code.range(of: "}", range: g.upperBound..<code.endIndex) else {
            return XCTFail("단조 수락 가드(더 새로운 샘플만)를 찾지 못했다")
        }
        let branch = compact(String(code[g.upperBound..<e.upperBound]))
        XCTAssertTrue(branch.contains("markHKStreamAlive(receivedAt: now)"),
                      "중복·역순 샘플이 스트림 생존으로 기록되지 않는다 — 워치독이 멀쩡한 스트림을 끊는다")
        XCTAssertFalse(branch.contains("rawDepth"), "중복·역순 샘플이 수심을 되돌리면 안 된다")
    }

    // 수심으로 쓰지 않은 샘플이 통합 신선도 시계를 갱신하면, 그 시계를 읽는 모든 경고가 침묵한다 —
    // isStale(SENSOR DELAY), isUnavailable(SENSOR LOST), 전체 화면. 수심이 멈춘 채 경고가 하나도 뜨지 않는다.
    func testStreamAliveMarkerNeverTouchesTheGenericFreshnessClock() throws {
        let src = try source("DiveSensorManager.swift")
        let mark = compact(try XCTUnwrap(body(of: "private func markHKStreamAlive(receivedAt now: Date) {", in: src)))
        XCTAssertTrue(mark.contains("lastHKDepthTime = now"), "스트림 생존 시각을 기록하지 않는다")
        XCTAssertFalse(mark.contains("lastDepthUpdateTime"),
                       "수심을 갱신하지 않은 샘플이 통합 신선도 시계를 되돌린다 — SENSOR DELAY·LOST·전체 화면이 전부 침묵한다")
        XCTAssertFalse(mark.contains("lastDepthUpdateMonotonic"),
                       "monotonic 신선도까지 되돌린다 — 위와 같은 침묵 경로")
        XCTAssertTrue(compact(src).contains("private func recordAcceptedDepthSample(measuredAt: Date, freshnessAt: Date? = nil) { let now = Date()"),
                      "통합 시계의 유일한 정상 갱신 경로(recordAcceptedDepthSample)가 바뀌었다 — 계약을 다시 확인하라")
    }

    // CM이 cmLiveSeconds(3 s) 안에 값을 줬으면 어느 수심에서나 CM이 수심이다 — HK는 스트림 생존만 남긴다. 한계 대역에서 CM 값이 고정됐을 때만,
    // CM 수신 때와 같은 정책 함수로 대역 수심을 다시 정한다(양쪽으로 — 낡은 HK는 쓰지 않고, 지난 HK 값을 붙잡지도 않는다).
    // 이 분기는 신선도 시계를 만지지 않는다.
    func testCMPrimaryWindowKeepsHKWarmAndRecomputesTheBandWithTheSameRule() throws {
        let src = compact(try source("DiveSensorManager.swift"))
        let anchor = "if now.timeIntervalSince(lastCMDepthTime) < HKDepthAcceptance.cmLiveSeconds {"
        let whole = anchor + " lastHKDepthTime = now if cmSourceRequiresFallback, cmPinnedValue.isPinned, let cmDepth = latestCMDepth { let banded = DepthAvailabilityPolicy.limitBandDepth(cm: cmDepth, cmPinned: true, cmPinnedSince: cmPinnedValue.pinnedSince, hk: latestHKDepth, hkMeasuredAt: latestHKMeasurementTime, now: now) rawDepth = banded currentDepthSource = banded > cmDepth ? .hk : .cm if banded > cmDepth { noteFreshHKDepthForRestoredNotice(measuredAt: latestHKMeasurementTime) sparseAscentRate.noteHKOwnsDepth() } } return }"
        XCTAssertTrue(src.contains(whole),
                      """
                      CM 우선 구간의 HK 처리 형태가 바뀌었다. 지켜야 하는 것: (1) HK 생존을 기록한다 — 6 m를 지날 때 \
                      HK가 '끊긴 것'으로 보이지 않게, (2) 대역 밖에서는 수심을 건드리지 않는다, (3) 대역에서는 CM 수신과 같은 \
                      정책 함수(측정 시각 둘, 한계에 고정된 CM인지)로 정한다, (4) 통합 신선도 시계를 찍지 않는다, \
                      (5) 'Dive session restored'는 대역 수심이 HK 값이 됐을 때만 묻는다, (6) 살아 있는 CM 옆의 HK는 CM이 한계에 고정됐을 때만 수심을 바꾼다.
                      """)
        XCTAssertFalse(src.contains("if banded > rawDepth"), "올리기만 하는 대역 갱신이 돌아왔다 — 지난 HK 계단이 CM 한 틱 동안 남는다")
    }

    // CM 우선 keep-alive는 '더 새로운가' 가드보다 **앞**에 있어야 한다. CM은 매초 수락 시각을 '지금'까지 밀어 올리고
    // HK 샘플의 측정 시각은 그보다 과거다 — 가드가 먼저면 이 구간의 HK 샘플이 전부 중복 취급되어
    // 대역의 '더 깊은 HK'가 반영되지 않는다.
    func testCMKeepAliveRunsBeforeTheNewnessGuard() throws {
        let src = SourceContractText.stripComments(try source("DiveSensorManager.swift"))
        let keepAlive = try XCTUnwrap(src.range(of: "if now.timeIntervalSince(lastCMDepthTime) < HKDepthAcceptance.cmLiveSeconds {"),
                                      "CM 우선 keep-alive를 찾지 못했다")
        let newness = try XCTUnwrap(src.range(of: "guard latest.measuredAt > latestAcceptedDepthSampleTime else {"),
                                    "단조 수락 가드를 찾지 못했다")
        XCTAssertLessThan(keepAlive.lowerBound, newness.lowerBound,
                          "'더 새로운가' 가드가 CM 우선 keep-alive보다 앞에 있다")
    }

    // 늦게 온 측정도 **쓰되**, 늦었다는 사실이 신선도 시계에 남아야 한다. 전부 수신 시각으로 찍으면 20 s 묵은 측정이
    // '라이브'로 표시되고 SENSOR DELAY가 영영 안 뜬다(상승 중이면 화면 수심이 실제보다 깊다).
    func testLateMeasurementsStillReportTheirAge() throws {
        let src = compact(try source("DiveSensorManager.swift"))
        XCTAssertTrue(src.contains("let freshnessStamp = DepthAvailabilityPolicy.hkFreshnessStamp(receivedAt: now, measuredAt: measuredAt, liveMaxAge: hkLiveSampleMaxAge)"),
                      """
                      늦은 측정의 신선도 매핑이 정책 함수에서 오지 않는다. 전부 수신 시각이면 지연을 알리는 표면이 없고, \
                      측정 시각 그대로면 정상 배달에서도 SENSOR DELAY가 깜빡인다 — 그 사이가 '측정 시각 + 5 s'다.
                      """)
        XCTAssertTrue(src.contains("recordAcceptedDepthSample(measuredAt: measuredAt, freshnessAt: freshnessStamp)"),
                      "계산한 신선도 시각이 수락 기록에 전달되지 않는다")
        XCTAssertFalse(src.contains("freshnessAt: now)"), "늦은 측정에도 수신 시각을 찍는 형태가 돌아왔다")
    }

    // MARK: - [B] 가용성은 한 축이다 (소스 계약)

    // 지워진 판정(HK 배달 5 s + 유예 3 s, '쓸 수 있는 수심' 15 s, 비율 구간 예외, 워크아웃 실패 → 수심 없음)이
    // 돌아오면 권한 한계 아래에서 배달 주기마다 수심 숫자가 가려진다.
    func testTheHandoffModelIsGone() throws {
        let src = compact(try source("DiveSensorManager.swift"))
        for removed in ["hasFreshAcceptedHKDepth", "cmStillAuthoritativeInRatioBand", "handoffGraceExpired",
                        "cmLimitDetectedAtMonotonic", "lastUsableHKDepthAt", "hkUsableDepthMaxGap",
                        "depthHandoffGraceSeconds", "beginDepthHandoffIfNeeded", "measurementIsUsableDepth"] {
            XCTAssertFalse(src.contains(removed), "\(removed)가 돌아왔다 — 가용성 판정에 두 번째 축이 생겼다")
        }
        XCTAssertFalse(src.contains("= .handoffPending"), ".handoffPending을 만드는 대입이 있다")
        XCTAssertFalse(src.contains(": .handoffPending"), ".handoffPending을 만드는 삼항이 있다")
        XCTAssertFalse(src.contains(".unavailable(.workoutStartupFailed)"),
                       "워크아웃 시작 실패가 수심을 가린다 — 수심 표시는 워크아웃에 달려 있으면 안 된다")
        XCTAssertFalse(src.contains(".unavailable(.healthKitQueryFailed)"),
                       "쿼리 오류가 직접 수심을 가린다 — 사유 표기는 currentDepthUnavailableReason만 정한다")
    }

    func testAvailabilityIsDecidedByThePolicyAlone() throws {
        let raw = try source("DiveSensorManager.swift")
        let src = compact(raw)
        XCTAssertTrue(src.contains("var isUnavailable: Bool { depthVerdict.unavailable }"),
                      "isUnavailable(SENSOR LOST·프리다이브 샘플 중단·센서 유실 종료의 입력)이 정책 판정이 아니다")
        XCTAssertTrue(src.contains("private var depthVerdict: DepthAvailabilityPolicy.Verdict { DepthAvailabilityPolicy.decide(clockAge: timeSinceLastSensorUpdate, hkIsPrimary: hkIsPrimaryDepthSource, receivedThisDive: depthSampleReceivedThisDive) }"),
                      "정책의 입력이 통합 신선도 시계·구간·이번 다이브 수신 여부가 아니다")
        XCTAssertTrue(src.contains("var hkIsPrimaryDepthSource: Bool { DepthAvailabilityPolicy.hkIsPrimary( cmState: cmDepthLimitState, lastAcceptedDepth: rawDepth, cmMaximumDepth: cmAuthorizedMaximumDepth) }"),
                      "HK 주 구간 판정의 입력이 바뀌었다 — 마지막 수락이 HK라는 것만으로 HK 주 구간이 되면 수영장 게이트가 60 s로 밀린다")
        let refresh = compact(try XCTUnwrap(body(of: "private func refreshDepthAvailability() {", in: raw)))
        XCTAssertTrue(refresh.contains("guard isDiveActive else { return } if depthVerdict.overlay { setDepthAvailability(.unavailable(currentDepthUnavailableReason)) } else { setDepthAvailability(.available) }"),
                      "전체 화면의 게시 상태가 정책의 overlay와 같지 않다")
        // 게시 상태를 '수심 없음'으로 만드는 곳은 refresh 한 곳뿐이다.
        XCTAssertEqual(src.components(separatedBy: "(.unavailable(").count - 1, 1,
                       ".unavailable을 만드는 자리가 refreshDepthAvailability 밖에 생겼다")
        XCTAssertFalse(src.contains("depthAvailability = .unavailable"), "게시 상태를 직접 '수심 없음'으로 대입한다")
        XCTAssertTrue(src.contains("if self.isUnavailable { self.sensorFreshness = .lost"),
                      "신선도 배지의 lost가 isUnavailable과 다른 판정을 쓴다")
    }

    // SENSOR DELAY(isStale)는 정책의 임계 하나를 읽는다. HealthKit만 수심을 주는 구간에서는 SENSOR LOST(30 s) 전까지
    // 수심이 멈춘 것을 알리는 유일한 신호다 — 임계를 늘리거나 다른 판정으로 바꾸면 멈춘 수심 아래에서 경고가 사라진다.
    // 재생 모델(DepthReplayModel)도 같은 상수를 읽으므로, 값 자체는 DepthAvailabilityPolicyTests가 5 s로 고정한다.
    func testSensorDelayReadsThePolicyThreshold() throws {
        let src = compact(try source("DiveSensorManager.swift"))
        XCTAssertTrue(src.contains("var isStale: Bool { timeSinceLastSensorUpdate > DepthAvailabilityPolicy.staleAfter }"),
                      "isStale이 정책의 임계(5 s)를 통합 신선도 시계로 읽지 않는다")
        XCTAssertEqual(src.components(separatedBy: "var isStale: Bool {").count - 1, 1)
        XCTAssertEqual(DepthReplayModel.staleAfter, DepthAvailabilityPolicy.staleAfter,
                       "재생 모델이 출시 임계와 다른 값으로 낡음을 판정한다")
    }

    // 워크아웃 시작 실패와 쿼리 오류는 수심 가용성을 건드리지 않는다.
    func testWorkoutFailureAndQueryErrorsDoNotTouchAvailability() throws {
        let raw = try source("DiveSensorManager.swift")
        let failure = compact(try XCTUnwrap(body(of: "private func applyStartupFailureDecision(", in: raw)))
        XCTAssertFalse(failure.contains("depthAvailability"), "워크아웃 시작 실패가 수심 가용성을 바꾼다")
        XCTAssertFalse(failure.contains("setDepthAvailability"), "워크아웃 시작 실패가 수심 가용성을 바꾼다")
        let query = compact(try XCTUnwrap(body(of: "private func handleDepthQueryError(", in: raw)))
        XCTAssertFalse(query.contains("epthAvailability"), "쿼리 오류가 수심 가용성을 바꾼다")
        XCTAssertTrue(query.contains("lastHKDepthQueryErrorMessage = message"), "쿼리 오류 메시지를 남기지 않는다")
    }

    // 한계 대역(권한 최대 수심의 90 % 이상, 접근·초과 상태)에서도 CM이 준 값을 따른다 — HK가 있다고 CM을 버리거나
    // 깊은 쪽으로만 받으면 상승이 화면에 나타나지 않는다(프리다이브 기록의 '6.93 ×9 → 4.99').
    func testLimitBandFollowsCoreMotionThroughThePolicy() throws {
        let src = compact(try source("DiveSensorManager.swift"))
        XCTAssertTrue(src.contains("if DepthSourceArbitration.cmRequiresFallback( state: update.state, depthMeters: cmDepth, maximumDepthMeters: update.maximumDepthMeters ) { let banded = DepthAvailabilityPolicy.limitBandDepth(cm: cmDepth, cmPinned: cmPinnedValue.isPinned, cmPinnedSince: cmPinnedValue.pinnedSince, hk: latestHKDepth, hkMeasuredAt: latestHKMeasurementTime, now: Date()) rawDepth = banded currentDepthSource = banded > cmDepth ? .hk : .cm } else { rawDepth = cmDepth currentDepthSource = .cm } recordAcceptedDepthSample(measuredAt: update.measuredAt) setDepthAvailability(.available) if currentDepthSource == .hk { noteFreshHKDepthForRestoredNotice(measuredAt: latestHKMeasurementTime) } }"),
                      "한계 대역의 CM 수락 형태가 바뀌었다 — 대역 수심은 정책 함수(살아 있는 CM 값 그대로, CM이 한계에 고정됐을 때만 측정 5 s 안의 더 깊은 HK)여야 하고, 수락은 대역 안팎이 같은 한 줄이어야 한다")
        // 고정 판정은 CM 측정마다(수심 없는 보고 포함) 먹이고, 완전 초기화·센서 오류에서 비운다.
        XCTAssertTrue(src.contains("cmPinnedValue.note(depth: update.depthMeters, maximumDepth: update.maximumDepthMeters, measuredAt: update.measuredAt) guard let depthMeters = update.depthMeters, depthMeters.isFinite else {"),
                      "한계에 고정된 값의 판정을 수심 없는 보고보다 뒤에서 먹인다 — 수심 없는 보고가 반복을 끊지 못한다")
        XCTAssertEqual(src.components(separatedBy: "cmPinnedValue.note(").count - 1, 1)
        XCTAssertEqual(src.components(separatedBy: "cmPinnedValue = DepthAvailabilityPolicy.CMPinnedValue()").count - 1, 3,
                       "고정 판정을 비우는 곳이 선언 말고 완전 초기화·센서 오류 둘이 아니다")
        XCTAssertFalse(src.contains("cmDepth >= rawDepth"), "깊은 쪽만 받는 래칫이 돌아왔다 — 상승 중 수심이 멈춘다")
        XCTAssertTrue(src.contains("if update.state.requiresAlternateSource { lastCMDepthTime = .distantPast adoptNewestHKDepthAfterCoreMotionStops() } else if update.state == .notSubmerged,"),
                      "CM이 한계 밖(수심 없음)을 보고할 때 수심·가용성을 건드린다 — 더 새 HK 측정을 수심으로 받는 것 말고는 마지막 수심을 두고 시계만 흐르게 해야 한다")
        // 그 HK 수락은 HK 수신과 같은 한 자리(acceptHKDepth)다.
        XCTAssertEqual(src.components(separatedBy: "acceptHKDepth(").count - 1, 3, "HK 수락이 선언과 수신·CM 중단 두 호출 말고 다른 자리에 있다")
        XCTAssertTrue(src.contains("private func adoptNewestHKDepthAfterCoreMotionStops() { let now = Date() guard let depth = latestHKDepth, latestHKMeasurementTime > latestAcceptedDepthSampleTime, now.timeIntervalSince(latestHKMeasurementTime) <= DiveThresholds.hkDepthMaxSampleAge else { return } acceptHKDepth(depth, measuredAt: latestHKMeasurementTime, now: now) }"),
                      "CM이 수심을 주지 않게 될 때 마지막 수락 뒤에 잰 HK 측정을 수심으로 받지 않는다 — 한계를 넘는 하강의 마지막 CM 직전 HK가 다음 배달까지 사라진다")
    }

    // MARK: - [B] 결과 모델 (출시 코드의 정책 함수로 계산)

    // 배달 지연이 5 s 선을 넘나드는 흔들림 — 스트림은 살아 있으니 숫자를 가리면 안 된다.
    func testJitterAcrossFiveSecondsDoesNotFlap() {
        for lags in [[4.0, 6.0], [3.0, 7.0, 4.0], [4.5, 5.5, 6.5, 4.0]] {
            let r = HKZoneReplay.run(cadence: 5, lag: { lags[$0 % lags.count] })
            XCTAssertEqual(r.overlayFlashes, 0, "지연 \(lags) s 흔들림에서 전체 화면이 \(r.overlayFlashes)회 떴다")
            XCTAssertEqual(r.unavailableTenths, 0, "지연 \(lags) s 흔들림에서 SENSOR LOST 입력이 참이었다")
        }
    }

    // 배달이 늦기만 한 것은 숫자를 가릴 사유가 아니다 — 매번 더 새로운 수심이 온다.
    func testSustainedLagDoesNotHideTheDepth() {
        for lag in [6.0, 7.0, 12.0, 14.0] {
            let r = HKZoneReplay.run(cadence: 5, lag: { _ in lag })
            XCTAssertEqual(r.overlayFlashes, 0, "배달이 \(lag) s 늦을 뿐인데 전체 화면이 \(r.overlayFlashes)회 떴다")
            XCTAssertEqual(r.unavailableTenths, 0)
        }
    }

    // 반대 방향(누락 경고 방지): 묵은 측정만 오면 숫자는 보이되 SENSOR DELAY 입력이 내내 참이어야 한다.
    func testOldMeasurementsKeepTheDelaySignalUp() {
        for lag in [16.0, 19.0] {
            let r = HKZoneReplay.run(cadence: 5, lag: { _ in lag })
            XCTAssertEqual(r.overlayFlashes, 0)
            XCTAssertGreaterThan(Double(r.staleTenths) / Double(r.totalTenths), 0.98,
                                 "측정이 \(lag) s 묵었는데 낡음이 보고되지 않는 구간이 있다 — 멈춘 수심이 라이브로 남는다")
        }
    }

    // 수심이 실제로 갱신되지 않으면(중복·역순만 도착) 정직하게 낡아 간다: 5 s에 지연, 30 s에 유실, 60 s에 전체 화면.
    func testDuplicateOnlyStreamIsReportedHonestly() throws {
        let r = HKZoneReplay.run(cadence: 5, lag: { _ in 4 }, duplicate: { $0 >= 12 }, observeFrom: 55)
        XCTAssertEqual(r.lastAcceptedDelivery, 55, accuracy: 0.001)
        let stale = try XCTUnwrap(r.firstStaleAfter, "중복만 오는데 지연이 보고되지 않는다(누락 경고)")
        let lost = try XCTUnwrap(r.firstUnavailableAfter, "중복만 오는데 SENSOR LOST 입력이 서지 않는다(누락 경고)")
        let overlay = try XCTUnwrap(r.firstOverlayAfter, "중복만 오는데 전체 화면이 끝내 뜨지 않는다(누락 경고)")
        XCTAssertEqual(stale - 55, 5, accuracy: 0.11)
        XCTAssertEqual(lost - 55, DepthAvailabilityPolicy.hkPrimaryUnavailableAfter, accuracy: 0.11)
        XCTAssertEqual(overlay - 55, DepthAvailabilityPolicy.hkPrimaryOverlayAfter, accuracy: 0.11)
        XCTAssertEqual(r.overlayFlashes, 1, "지속 중복은 한 번 뜨고 유지해야 한다(깜빡이지 않는다)")
    }

    // 20 s 하드 캡 밖 샘플은 수락도 신선도도 아니다 — 이전 다이브 샘플이 현재 수심이 되면 안 된다.
    func testSamplesBeyondTheHardCapAreNotEvidenceOfAnything() throws {
        let r = HKZoneReplay.run(cadence: 5, lag: { $0 < 12 ? 4 : 25 }, observeFrom: 55)
        XCTAssertEqual(r.lastAcceptedDelivery, 55, accuracy: 0.001, "캡 밖 샘플이 수심으로 수락됐다")
        let overlay = try XCTUnwrap(r.firstOverlayAfter, "20 s를 넘는 샘플만 오는데 전체 화면이 뜨지 않는다 — 누락 경고(상해 방향)")
        XCTAssertEqual(overlay - 55, DepthAvailabilityPolicy.hkPrimaryOverlayAfter, accuracy: 0.11)
    }

    // 진짜 끊김은 30 s에 SENSOR LOST 입력, 60 s에 전체 화면(안전 방향).
    func testRealOutageStillEscalates() throws {
        let r = HKZoneReplay.run(cadence: 5, lag: { _ in 4 }, stopDeliveriesAt: 120, observeFrom: 115)
        let lost = try XCTUnwrap(r.firstUnavailableAfter, "HK가 끊겼는데 SENSOR LOST 입력이 서지 않는다 — 누락 경고(상해 방향)")
        let overlay = try XCTUnwrap(r.firstOverlayAfter, "HK가 끊겼는데 전체 화면이 뜨지 않는다 — 누락 경고(상해 방향)")
        XCTAssertEqual(lost - r.lastAcceptedDelivery, DepthAvailabilityPolicy.hkPrimaryUnavailableAfter, accuracy: 0.11)
        XCTAssertEqual(overlay - r.lastAcceptedDelivery, DepthAvailabilityPolicy.hkPrimaryOverlayAfter, accuracy: 0.11)
    }

    // 5 m 안전정지처럼 5.4 m 경계를 오르내려도 CM이 값을 주는 한 화면은 CM을 따르고 경고가 없다.
    func testHoveringAcrossTheBandBoundaryFollowsCoreMotion() {
        for mapping in ReplayCMStateMapping.allCases {
            var model = DepthReplayModel(diveStartedAt: 0)
            for second in 1...180 {
                let depth = 5.5 + 0.4 * sin(Double(second) / 6)      // 5.1–5.9 m
                let t = Double(second)
                XCTAssertFalse(model.verdict(at: t).unavailable, "\(mapping) t=\(second)")
                XCTAssertFalse(model.isStale(at: t), "\(mapping) t=\(second): CM이 매초 오는데 낡음이 섰다")
                model.cm(depth: depth, state: mapping.state(forDepth: depth), at: t)
                XCTAssertEqual(model.rawDepth, depth, "\(mapping) t=\(second): 대역 경계에서 CM 값이 반영되지 않았다")
            }
        }
    }

    // 오너 수영장 게이트: 얕은 물(3 m)에서 센서가 죽으면 15 s에 전체 화면 — CM이 침묵하든 `.sensorDepthError`만 보고하든.
    func testADeadSensorInShallowWaterBringsTheOverlayAtFifteenSeconds() {
        for reportsError in [false, true] {
            var model = DepthReplayModel(diveStartedAt: 0)
            for second in 1...10 { model.cm(depth: 3.0, state: .submergedDeep, at: Double(second)) }
            var firstOverlay: Double?
            for tenth in 100...400 {
                let t = Double(tenth) / 10
                if reportsError, tenth % 10 == 0, tenth > 100 { model.cm(depth: nil, state: .sensorDepthError, at: t) }
                if model.verdict(at: t).overlay, firstOverlay == nil { firstOverlay = t }
            }
            XCTAssertEqual((firstOverlay ?? .infinity) - 10, DepthAvailabilityPolicy.cmPrimaryOverlayAfter, accuracy: 0.11,
                           "reportsError=\(reportsError): 얕은 물의 센서 유실이 15 s에 전체 화면으로 가지 않는다")
        }
    }

    // 같은 수영장 게이트에 펌프가 낀 경우: CM이 죽은 뒤 3 s가 지나(마지막 CM 수심 보고 뒤 cmLiveSeconds) 펌프가 HK 샘플 하나를 가져와 수락된다
    // (CM 마지막 측정보다 새롭다). 3 s 안에 온 HK는 살아 있는 CM 옆의 keep-alive라 수심도 시계도 바꾸지 못한다(아래 테스트).
    // 3 m의 HK 값은 HK 주 구간의 증거가 아니다 — 전체 화면과 SENSOR LOST는 그 샘플로부터 15 s다. 종전에는 마지막 수락이 HK라는
    // 이유로 HK 임계(30/60 s)가 걸려 전체 화면이 센서가 죽은 지 약 62 s 뒤에야 떴다.
    func testOneHealthKitSampleAfterTheShallowSensorDiesKeepsTheFifteenSecondGate() {
        for reportsError in [false, true] {
            for (measuredAt, receivedAt) in [(10.4, 13.0), (10.05, 13.4), (12.0, 13.6)] {
                var model = DepthReplayModel(diveStartedAt: 0)
                for second in 1...10 { model.cm(depth: 3.0, state: .submergedDeep, at: Double(second)) }
                var firstOverlay: Double?
                var firstUnavailable: Double?
                for tenth in 100...1000 {
                    let t = Double(tenth) / 10
                    if reportsError, tenth % 10 == 0, tenth > 100 { model.cm(depth: nil, state: .sensorDepthError, at: t) }
                    if abs(t - receivedAt) < 1e-9 {
                        model.hk(depth: 3.1, measuredAt: measuredAt, at: t)
                        XCTAssertEqual(model.rawDepth, 3.1, "시나리오 불성립: 펌프가 가져온 HK 샘플이 수락되지 않았다")
                    }
                    let verdict = model.verdict(at: t)
                    if verdict.overlay, firstOverlay == nil { firstOverlay = t }
                    if verdict.unavailable, firstUnavailable == nil { firstUnavailable = t }
                }
                let label = "reportsError=\(reportsError) HK 측정 \(measuredAt) s / 수신 \(receivedAt) s"
                XCTAssertFalse(model.hkIsPrimary(), "\(label): 3 m의 HK 샘플 하나가 HK 주 구간을 만들었다")
                XCTAssertEqual((firstOverlay ?? .infinity) - receivedAt, DepthAvailabilityPolicy.cmPrimaryOverlayAfter, accuracy: 0.11,
                               "\(label): 전체 화면이 마지막 수락 15 s 뒤가 아니다")
                XCTAssertEqual((firstUnavailable ?? .infinity) - receivedAt, DepthAvailabilityPolicy.cmPrimaryUnavailableAfter,
                               accuracy: 0.11, "\(label): SENSOR LOST 입력이 마지막 수락 15 s 뒤가 아니다")
                XCTAssertLessThan(firstOverlay ?? .infinity, 10 + 20, "\(label): 센서가 죽은 지 20 s가 지나도 전체 화면이 없다")
            }
        }
    }

    // 마지막 CM 수심 보고 뒤 3 s 안에 도착한 HK 샘플(펌프가 CM 침묵 2 s 뒤에 가져온다)은 어느 수심에서나 keep-alive일 뿐이다 — 수심도 신선도 시계도
    // 바꾸지 못하므로 센서가 죽은 얕은 물의 전체 화면은 마지막 CM 수심에서 15 s다(HK 샘플이 시계를 되살려 늦추지 못한다).
    func testAHealthKitSampleWithinThreeSecondsOfTheLastCoreMotionDepthIsKeepAliveOnly() {
        for (measuredAt, receivedAt) in [(10.4, 12.5), (11.5, 12.9), (12.0, 12.6)] {
            var model = DepthReplayModel(diveStartedAt: 0)
            for second in 1...10 { model.cm(depth: 3.0, state: .submergedDeep, at: Double(second)) }
            var firstOverlay: Double?
            for tenth in 100...400 {
                let t = Double(tenth) / 10
                if abs(t - receivedAt) < 1e-9 {
                    model.hk(depth: 3.3, measuredAt: measuredAt, at: t)
                    XCTAssertEqual(model.rawDepth, 3.0, "HK \(measuredAt)/\(receivedAt): 살아 있는 CM(3 s 안) 옆의 HK가 수심이 됐다")
                }
                if model.verdict(at: t).overlay, firstOverlay == nil { firstOverlay = t }
            }
            XCTAssertEqual(firstOverlay ?? .infinity, 10 + DepthAvailabilityPolicy.cmPrimaryOverlayAfter, accuracy: 0.11,
                           "HK \(measuredAt)/\(receivedAt): keep-alive HK 샘플이 통합 시계를 되살렸다")
        }
    }

    // 실제 DiveSensorManager: 3 m에서 CM이 멈춘 뒤 HK 샘플 하나가 수락돼도(수심이 HK 값) HK 주 구간이 아니다.
    // 대조: 마지막 수락 수심이 한계 대역(5.4 m) 이상이면 HK 주 구간이다.
    @MainActor
    func testTheRealSensorManagerDoesNotTurnOneShallowHealthKitSampleIntoTheHealthKitZone() async throws {
        let suiteName = "SensorWarningScopeTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        func run(hkDepth: Double) -> (rawDepth: Double, hkPrimary: Bool) {
            let sm = DiveSensorManager()
            sm.depthDiagnosticsDefaults = defaults
            sm.setDiveActive(true)
            let base = Date().addingTimeInterval(-6)
            for i in 0...2 {
                sm.updateDepthFromSubmersion(CMDepthMeasurementUpdate(depthMeters: 3.0, state: .submergedDeep, maximumDepthMeters: 6,
                                                                      measuredAt: base.addingTimeInterval(Double(i))))
            }
            // CM이 멈춘 지 2 s 넘어 펌프가 가져온 샘플(측정은 CM 마지막보다 새롭다).
            sm.ingestHKDepth([HKDepthReading.builderReading(mostRecentMeters: hkDepth, intervalEnd: base.addingTimeInterval(3))!],
                             via: .initial)
            let out = (sm.rawDepth, sm.hkIsPrimaryDepthSource)
            sm.stopDiveWorkout()
            sm.setDiveActive(false)
            return out
        }
        let shallow = run(hkDepth: 3.1)
        XCTAssertEqual(shallow.rawDepth, 3.1, accuracy: 1e-9, "시나리오 불성립: HK 샘플이 수락되지 않았다")
        XCTAssertFalse(shallow.hkPrimary, "3 m의 HK 샘플 하나가 HK 주 구간(30/60 s)을 만들었다 — 수영장 게이트가 60 s로 밀린다")
        let deep = run(hkDepth: 5.6)
        XCTAssertEqual(deep.rawDepth, 5.6, accuracy: 1e-9)
        XCTAssertTrue(deep.hkPrimary, "한계 대역 이상의 HK 수심이 HK 주 구간이 아니다")
    }

    // 마지막 수락이 HK여도 얕은 물(5.4 m 미만)은 CoreMotion 임계(15/15 s)다 — 수영장 게이트(센서를 가리면 15 s)가 HK 샘플 하나로
    // 60 s로 밀리지 않게. CM이 아예 없는 구성(동작·피트니스 거부)에서 HK가 펌프 주기(2.5 s)로 오면 경고가 없고, 끊기면 15 s에
    // 전체 화면이다. 배달이 20 s 주기로만 오면 주기마다 15 s 뒤 전체 화면이 선다 — 수영장 게이트를 지키는 대가다.
    // 한계 대역 이상의 HK 값은 그대로 HK 임계(30/60 s)다.
    func testHealthKitOnlyDepthInShallowWaterUsesTheCoreMotionThresholds() {
        func run(depth: Double, cadence: Double, lastDelivery: Double)
            -> (overlayTenths: Int, unavailableTenths: Int, firstOverlayAfterStop: Double?) {
            var model = DepthReplayModel(diveStartedAt: 0)
            var overlayTenths = 0, unavailableTenths = 0
            var firstOverlayAfterStop: Double?
            var next = 5.0
            for tenth in 0...3000 {
                let t = Double(tenth) / 10
                if t + 1e-9 >= next, next <= lastDelivery + 1e-9 {
                    model.hk(depth: depth, measuredAt: t, at: t)
                    next += cadence
                }
                let verdict = model.verdict(at: t)
                if t <= lastDelivery {
                    if verdict.overlay { overlayTenths += 1 }
                    if verdict.unavailable { unavailableTenths += 1 }
                } else if verdict.overlay, firstOverlayAfterStop == nil {
                    firstOverlayAfterStop = t
                }
            }
            return (overlayTenths, unavailableTenths, firstOverlayAfterStop.map { $0 - lastDelivery })
        }
        // 3 m, 펌프 주기 — 경고 없음, 끊기면 15 s.
        let pumped = run(depth: 3.0, cadence: 2.5, lastDelivery: 200)
        XCTAssertEqual(pumped.overlayTenths, 0, "HK만 오는 얕은 물에서 2.5 s 주기 배달이 전체 화면을 띄웠다")
        XCTAssertEqual(pumped.unavailableTenths, 0)
        XCTAssertEqual(pumped.firstOverlayAfterStop ?? .infinity, DepthAvailabilityPolicy.cmPrimaryOverlayAfter, accuracy: 0.11,
                       "얕은 물에서 HK가 끊긴 뒤 15 s에 전체 화면이 떠야 한다(수영장 게이트)")
        // 3 m, 20 s 주기 — 주기마다 15 s 뒤 전체 화면(알고 받아들인 대가).
        let sparse = run(depth: 3.0, cadence: 20, lastDelivery: 205)
        XCTAssertGreaterThan(sparse.overlayTenths, 0, "얕은 물의 20 s 주기 배달이 HK 임계로 판정됐다 — 수영장 게이트가 60 s로 밀린다")
        // 8 m, 20 s 주기 — 한계 대역 이상이라 HK 임계: 경고 없음, 끊기면 60 s.
        let deep = run(depth: 8.0, cadence: 20, lastDelivery: 205)
        XCTAssertEqual(deep.overlayTenths, 0, "한계 대역 아래의 20 s 주기 배달이 전체 화면을 띄웠다")
        XCTAssertEqual(deep.unavailableTenths, 0, "한계 대역 아래의 20 s 주기 배달이 SENSOR LOST 입력을 세웠다")
        XCTAssertEqual(deep.firstOverlayAfterStop ?? .infinity, DepthAvailabilityPolicy.hkPrimaryOverlayAfter, accuracy: 0.11,
                       "HK가 끊긴 뒤 60 s에 전체 화면이 떠야 한다")
    }

    // 이번 다이브에 수심을 한 번도 받지 못했으면 15 s에 전체 화면(보여 줄 측정이 없다). 물 밖 능동 보고는 시계를 살린다.
    func testNeverReceivedThisDiveWarnsAtFifteenSecondsUnlessCMReportsOutOfWater() {
        let silent = DepthReplayModel(diveStartedAt: 0)
        XCTAssertFalse(silent.verdict(at: 15).overlay)
        XCTAssertTrue(silent.verdict(at: 15.1).overlay)
        var deck = DepthReplayModel(diveStartedAt: 0)
        for second in 1...120 {
            deck.cm(depth: nil, state: .notSubmerged, at: Double(second))
            XCTAssertFalse(deck.verdict(at: Double(second) + 0.9).overlay, "갑판 대기 \(second) s: 물 밖 보고가 오는데 전체 화면이 떴다")
        }
    }

    // MARK: - [A] 물 밖 증거 · 워치독

    func testOutOfWaterEvidenceNeedsActiveReportAndShallowDepth() throws {
        let src = try source("DiveSensorManager.swift")
        let def = compact(try XCTUnwrap(body(of: "var cmReportsOutOfWater: Bool {", in: src)))
        XCTAssertTrue(def.contains("Date().timeIntervalSince(lastCMNotSubmergedAt) <= cmOutOfWaterEvidenceMaxAge"),
                      "물 밖 증거에 CM의 최근 능동 보고 조건이 없다 — 침묵을 물 밖으로 오인한다")
        XCTAssertTrue(def.contains("rawDepth < DiveThresholds.surfaceConfirmDepth"),
                      "물 밖 증거에 수면대 수심 조건이 없다 — 수중에서 CM이 잘못 보고하면 경고·복구가 무력화된다")
        XCTAssertTrue(compact(src).contains("if update.state == .notSubmerged { lastCMNotSubmergedAt = Date() }"),
                      "CM .notSubmerged 보고 시각을 기록하지 않는다")
    }

    // 워치독은 물 밖에서 판정하지 않고, 리더 쿼리를 다시 실행하지 않는다(펌프의 일).
    // writer의 침묵은 '마지막 배달'만이 아니라 HealthKit이 필요해진 시각·워크아웃이 살아난 시각부터 잰다.
    func testWatchdogSkipsOutOfWaterAndMeasuresSilenceFromWhenHealthKitWasNeeded() throws {
        let raw = try source("DiveSensorManager.swift")
        let watchdog = compact(try XCTUnwrap(body(of: "private func startHKWatchdog() {", in: raw)))
        guard let g = watchdog.range(of: "guard !self.cmReportsOutOfWater else { return }"),
              let h = watchdog.range(of: "let silenceFrom = WorkoutWriterWatchdog.silenceReference( lastHKDepthTime: self.lastHKDepthTime, lastSampleDeliveredAt: self.lastHKSampleDeliveredAt, hkNeededSince: self.hkNeededSince ?? now, workoutActivatedAt: self.workoutActivatedAt, lastReArmAt: self.lastWriterReArmAt)"),
              let age = watchdog.range(of: "let hkAge = now.timeIntervalSince(silenceFrom)"),
              let decide = watchdog.range(of: "let writerDecision = WorkoutWriterWatchdog.decide(.init(") else {
            return XCTFail("""
                워치독이 물 밖을 건너뛰지 않거나 침묵의 기준 시각이 바뀌었다. 마지막 배달만 기준으로 삼으면 한계 대역에 처음 \
                들어선 순간 '영원히 조용했다'가 되어 멀쩡한 워크아웃을 끊는다.
                """)
        }
        XCTAssertTrue(g.lowerBound < h.lowerBound && h.lowerBound < age.lowerBound && age.lowerBound < decide.lowerBound,
                      "물 밖 가드 → 침묵 기준 → 판정 순서가 아니다")
        XCTAssertTrue(watchdog.contains("hkSilentSeconds: hkAge, pumpRequeriesWhileSilent: pumpRequeries,"),
                      "판정이 침묵 길이와 그 사이의 리더 재실행 횟수를 받지 않는다")
        XCTAssertTrue(watchdog.contains("let pumpRequeries = self.hkPump.requeries(since: silenceFrom)"),
                      "재실행 횟수를 침묵 구간 안에서 세지 않는다")
        XCTAssertFalse(watchdog.contains("startDepthSensor()"),
                       "워치독이 리더 쿼리를 다시 실행한다 — 재실행은 펌프가 맡는다(둘이 같이 하면 서로의 쿼리를 끊는다)")
    }

    // MARK: - [C] 오버레이 · 햅틱 단일 술어와 감쇠

    func testOverlayAndHapticShareOnePredicate() throws {
        let src = compact(try source("DiveMainView.swift"))
        XCTAssertTrue(src.contains("if sensorManager.depthAvailability.isUnavailable, depthUnavailableWarningApplies, !showDiveEndConfirmation { transientDepthUnavailableView }"),
                      "오버레이가 공통 술어를 쓰지 않는다")
        XCTAssertTrue(src.contains("} else if !depthUnavailableWarningApplies || showDiveEndConfirmation {"),
                      "햅틱이 오버레이와 같은 술어로 게이트되지 않는다 — 프리다이브 수면 휴식·STA·종료 확인창에서 햅틱만 울린다")
        XCTAssertTrue(src.contains("if oldValue.isUnavailable {"), "사유만 바뀐 전이에 다시 울린다")
        XCTAssertTrue(src.contains("Date().timeIntervalSince(last) < 30"), "30 s 재진입 감쇠가 없다")
    }

    func testFreedivePredicateRequiresADepthUsingSession() throws {
        let src = try source("DiveMainView.swift")
        let def = compact(try XCTUnwrap(body(of: "private var depthUnavailableWarningApplies: Bool {", in: src)))
        XCTAssertTrue(def.contains("let sessionUsesDepth = freediveSessionDiscipline.usesDepthSensor || freediveDepthCaptureEnabled"),
                      "STA처럼 수심을 쓰지 않는 프리다이브 세션에도 '수심 센서 없음'이 뜬다")
        XCTAssertTrue(def.contains("depthDisciplineActive = sessionUsesDepth && (freediveEngine.phase == .diving || freediveEngine.isManualDiveActive)"),
                      """
                      프리다이브 술어가 '수심을 쓰는 세션'과 '잠수 중' 둘 다로 게이트되지 않는다. 정의만 있고 쓰지 않으면 \
                      STA·비-울트라 DYN에 '수심 센서 없음'이 뜨고(탭도 막힌다), 수면 휴식에도 경고한다(1d6132f 불변식).
                      """)
        XCTAssertTrue(def.contains("depthDisciplineActive = isDiving"), "스쿠버 술어가 바뀌었다 — 다이브 중 전체에서 경고해야 한다")
    }

    // MARK: - [E] 프리다이브 수심 기록은 하드웨어가 있을 때만

    func testFreediveDepthCaptureRequiresDepthHardware() throws {
        let src = compact(try source("DiveMainView.swift"))
        let n = src.components(separatedBy: "(freediveSessionDiscipline.isDynamicFamily && startWorkout && DiveSensorManager.hasActionButton)").count - 1
        XCTAssertEqual(n, 2, "DYN 수심 기록 두 곳(신규·재개)이 모두 수심 하드웨어 신호를 봐야 한다 — 비-울트라에서 15 s 뒤 센서 상실")
    }

    // MARK: - [F] Ready는 정상 잠김

    func testReadyArmedIsNotAWaterLockInconsistency() throws {
        let ctrl = compact(try source("DiveSessionController.swift"))
        XCTAssertTrue(ctrl.contains("if isWaterLockActive && enginePhase != .diving && enginePhase != .surfacing && enginePhase != .armed {"),
                      "Ready(.armed)의 워터락을 불일치로 본다 — 손목을 올릴 때마다 stopDiveWorkout이 수심 파이프라인을 리셋한다")
        let view = compact(try source("DiveMainView.swift"))
        XCTAssertTrue(view.contains("if !sessionController.sensorLostHoldActive && !isDiveEnding && !isReadyMode { sessionController.validateWaterLockConsistency()"),
                      "호출부가 Ready를 건너뛰지 않는다(방어 2선)")
    }

    // MARK: - 복구·센서 상태 배선

    func testRecoveryAndSensorStatusReceiveEvidence() throws {
        let view = compact(try source("DiveMainView.swift"))
        XCTAssertTrue(view.contains("sessionController.checkRecoveryTimeout(outOfWaterEvidence: sensorManager.cmReportsOutOfWater)"),
                      "복구 타임아웃에 물 밖 증거가 전달되지 않는다 — 배 위 재실행이 항상 'NO DEPTH SENSOR' hold로 끝난다")
        // v2.0.1 (감사 2라운드): 출수 확정은 **최근 관측일 때만** 완화 근거가 된다.
        //   waterContactEvidence는 리셋 없는 래치였고 CM은 상태 변화에만 게시하므로, 1차 다이브의
        //   출수가 2차 다이브의 진짜 센서 상실을 caution으로 강등시켰다. 신선도 조건이 그것을 막는다.
        //   (완화 자체는 유지 — 사다리 출수 뒤 갑판에서 SENSOR LOST가 반복되던 원래 결함은 그대로 고쳐져 있다.)
        XCTAssertTrue(view.contains("waterExitConfirmed: vm.waterContactEvidence == .confirmedExited && vm.waterContactEvidenceIsFresh())"),
                      "센서 상태 판정에 출수 확정(+신선도)이 전달되지 않는다 — 사다리 출수 뒤 갑판에서 SENSOR LOST가 반복된다")
    }
}
