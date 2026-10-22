//
//  DatumProfileChartTests.swift
//  DiveComputerTests
//
//  Datum 로그 상세 프로필 차트(프로필 차트 플래그 UIRenewal.datumProfileChart — 2.2 on/final 화면별 플래그, Release ON) — 오너 결정 2026-09-27 §1.8.
//
//  지키는 계약:
//   P1 점은 각 샘플의 t(분)에 놓인다 — 인덱스가 아니다(워치가 3600개를 넘으면 솎아 간격이 2초/1초로 섞인다).
//   P2 스크럽은 시각이 가장 가까운 샘플을 고르고, 판독의 수심·수온은 그 **같은 샘플**에서 온다.
//   P3 수온 띠의 선은 수온이 없는 샘플에서 끊긴다 — 빈 구간을 잇지 않는다. 빈 구간 시각의 판독 수온은 대시.
//   P4 띠의 눈금·범위는 그린 샘플의 최저·최고(사용자 단위)이고 라벨에 단위 기호가 붙는다. 로그 요약값이 아니다.
//   P5 수온 샘플이 없으면 띠를 숨긴다(평평한 가짜 선 금지).
//   P6 두 차트는 같은 x 도메인·같은 선택 상태를 쓰고, 이중 y축 매핑이 없다(소스 계약).
//   P7 플래그가 꺼져 있으면 상세 화면은 종전 차트를 그린다(소스 계약) — 기존 차트 테스트는 그대로 통과해야 한다.
//   P8 새 문자열 다섯 개가 14개 로케일에 한 번씩, 형식 지정자가 맞다(2026-09-28 리뷰 반영으로 VoiceOver 문구 셋 추가).
//   P9 두 잉크가 카드 위에서 그래픽 대비 3:1을 넘는다(라이트·다크).
//   P10 두 차트의 y축 라벨이 같은 폭의 열(axisLabel · axisLabelWidth)을 쓴다 — 플롯 x와 스크럽 룰이 맞는 이유(소스 계약).
//   P11 세 잉크가 공용 Datum 토큰(datum/foundation 컬러셋)과 네 변형 모두 같은 값이다 — 통합 때 별칭으로 바꿔도 무해.
//   P12 시간축은 처음·끝 라벨이 카드 안에 남는다: 보통 크기 5개 이하 눈금, 접근성 크기는 처음과 끝 둘, 끝은 안쪽으로.
//   P13 VoiceOver: 판독은 값마다 계열 이름을 붙이고 빈 구간을 말로 읽는다. 오디오 그래프는 샘플 시각에 점을 두고
//       수온 빈 구간을 채우지 않는다.
//

import XCTest
import SwiftUI
import UIKit
import Accessibility
@testable import DiveComputer

@MainActor
final class DatumProfileChartTests: XCTestCase {

    // MARK: - 픽스처

    /// 워치 RouteEstimator와 같은 솎음 규칙(3600을 넘으면 2개 중 1개)으로 만든 비균일 프로필.
    ///   depth = t / 100 m, temp = 10 + t / 1000 °C — 판독 값에서 원래 시각을 되읽을 수 있게.
    private func watchLikeProfile(durationSec: Int, maxSamples: Int = 3600) -> [DepthProfilePoint] {
        var ts: [Int] = []
        for t in 0..<durationSec {
            ts.append(t)
            if ts.count > maxSamples { ts = stride(from: 0, to: ts.count, by: 2).map { ts[$0] } }
        }
        return ts.map { DepthProfilePoint(t: $0, depth: Double($0) / 100, temp: 10 + Double($0) / 1000, hr: nil) }
    }

    private func points(_ profile: [DepthProfilePoint], depth: DepthUnit = .meters,
                        temp: TemperatureUnit = .celsius) -> [DatumProfileModel.PlotPoint] {
        DatumProfileModel.plotPoints(profile: profile, depthUnit: depth, temperatureUnit: temp)
    }

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// 주석(줄 전체·줄 끝)을 지우고 공백을 하나로 접는다 — 주석에 인용된 문구가 계약을 통과시키지 않게.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                guard let r = line.range(of: "//") else { return String(line) }
                return String(line[line.startIndex..<r.lowerBound])
            }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func slice(_ s: String, from: String, to: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: from), "시작 앵커 없음: \(from)")
        let rest = s[a.upperBound...]
        let b = try XCTUnwrap(rest.range(of: to), "끝 앵커 없음: \(to)")
        return String(rest[rest.startIndex..<b.lowerBound])
    }

    // MARK: - P1 시각 배치

    func testP1_fixtureIsNonUniformSoIndexPlacementWouldBeWrong() {
        let p = watchLikeProfile(durationSec: 5400)
        XCTAssertEqual(p.count, 3600)
        XCTAssertEqual(p[1].t - p[0].t, 2, "앞 60분은 2초 간격이어야 한다")
        XCTAssertEqual(p[p.count - 1].t - p[p.count - 2].t, 1, "뒤 30분은 1초 간격이어야 한다")
        XCTAssertEqual(p[p.count / 2].t, 3600, "인덱스 중앙은 시각 중앙(2700 s)이 아니다")
    }

    func testP1_pointsAreOnSampleTimeInMinutes() {
        let p = watchLikeProfile(durationSec: 5400)
        let pts = points(p)
        XCTAssertEqual(pts.count, p.count)
        for (i, pt) in pts.enumerated() {
            XCTAssertEqual(pt.t, p[i].t)
            XCTAssertEqual(pt.minutes, Double(p[i].t) / 60, accuracy: 1e-9, "x는 샘플 시각(분)이어야 한다")
        }
        XCTAssertEqual(pts[pts.count / 2].minutes, 60, accuracy: 1e-9, "인덱스 중앙 점은 60분 지점에 놓여야 한다")
    }

    func testP1_pointsAreOrderedByTimeAndDuplicateTimesKeepTheFirst() {
        let p = [DepthProfilePoint(t: 20, depth: 2, temp: 20, hr: nil),
                 DepthProfilePoint(t: 0, depth: 0, temp: 21, hr: nil),
                 DepthProfilePoint(t: 10, depth: 1, temp: nil, hr: nil),
                 DepthProfilePoint(t: 10, depth: 9, temp: 5, hr: nil)]
        let pts = points(p)
        XCTAssertEqual(pts.map(\.t), [0, 10, 20])
        XCTAssertEqual(pts[1].depthDisplay, 1, "같은 t가 두 번이면 먼저 온 샘플 — 스크럽이 한 시각에 한 값만 가리킨다")
        XCTAssertNil(pts[1].temperatureDisplay)
    }

    func testP1_valuesAreInTheUserUnit() {
        let p = [DepthProfilePoint(t: 0, depth: 10, temp: 20, hr: nil)]
        let pts = points(p, depth: .feet, temp: .fahrenheit)
        XCTAssertEqual(pts[0].depthDisplay, 32.8084, accuracy: 1e-3)
        XCTAssertEqual(pts[0].temperatureDisplay ?? 0, 68, accuracy: 1e-9)
        let domain = DatumProfileModel.depthDomain(points: pts, logMaxDepthMeters: 10, depthUnit: .feet)
        XCTAssertEqual(domain.upperBound, 0)
        XCTAssertEqual(domain.lowerBound, -32.8084 * 1.2, accuracy: 1e-3)
    }

    // MARK: - P2 스크럽

    func testP2_scrubPicksTheSampleNearestInTimeAndReadsBothValuesFromIt() throws {
        let p = watchLikeProfile(durationSec: 5400)
        let pts = points(p)
        // 45분 = 2700 s — 솎인 구간(짝수 t)에 실제 샘플이 있다. 인덱스 비례면 t 3600 근처가 나온다.
        let r = try XCTUnwrap(DatumProfileModel.readout(atMinutes: 45, points: pts, profile: p,
                                                        depthUnit: .meters, temperatureUnit: .celsius))
        XCTAssertEqual(r.t, 2700)
        XCTAssertEqual(r.depthText, UnitConversion.formatDepth(27.0, unit: .meters))
        XCTAssertEqual(r.temperatureText, UnitConversion.formatTemp(12.7, unit: .celsius), "수온은 같은 샘플(t 2700)의 값이어야 한다")
        XCTAssertEqual(r.timeText, "45:00")
        XCTAssertEqual(r.minutes, 45, accuracy: 1e-9, "룰은 고른 샘플의 시각에 선다")

        // 솎인 구간의 홀수 초(2701 s)는 앞뒤 샘플(2700·2702)과 같은 거리 — 앞 샘플.
        let tie = try XCTUnwrap(DatumProfileModel.nearestIndex(toMinutes: 2701.0 / 60, in: pts))
        XCTAssertEqual(pts[tie].t, 2700)
        // 2701.6 s는 2702에 더 가깝다.
        let near = try XCTUnwrap(DatumProfileModel.nearestIndex(toMinutes: 2701.6 / 60, in: pts))
        XCTAssertEqual(pts[near].t, 2702)
        // 1초 간격 구간(60분 이후)
        let late = try XCTUnwrap(DatumProfileModel.nearestIndex(toMinutes: 4000.4 / 60, in: pts))
        XCTAssertEqual(pts[late].t, 4000)
    }

    func testP2_scrubClampsToTheEndsAndIgnoresNoSelection() throws {
        let p = watchLikeProfile(durationSec: 600)
        let pts = points(p)
        XCTAssertEqual(try XCTUnwrap(DatumProfileModel.nearestIndex(toMinutes: -3, in: pts)), 0)
        XCTAssertEqual(try XCTUnwrap(DatumProfileModel.nearestIndex(toMinutes: 99, in: pts)), pts.count - 1)
        XCTAssertNil(DatumProfileModel.nearestIndex(toMinutes: .nan, in: pts))
        XCTAssertNil(DatumProfileModel.nearestIndex(toMinutes: 1, in: []))
        XCTAssertNil(DatumProfileModel.readout(atMinutes: nil, points: pts, profile: p,
                                               depthUnit: .meters, temperatureUnit: .celsius))
    }

    func testP2_readoutFormatsInTheUserUnitFromTheStoredMetricValue() throws {
        let p = [DepthProfilePoint(t: 0, depth: 0, temp: 24, hr: nil),
                 DepthProfilePoint(t: 754, depth: 18.4, temp: 21.3, hr: nil)]
        let r = try XCTUnwrap(DatumProfileModel.readout(atMinutes: 12.5, points: points(p, depth: .feet, temp: .fahrenheit),
                                                        profile: p, depthUnit: .feet, temperatureUnit: .fahrenheit))
        XCTAssertEqual(r.t, 754)
        XCTAssertEqual(r.timeText, "12:34")
        XCTAssertEqual(r.depthText, UnitConversion.formatDepth(18.4, unit: .feet), "변환은 제품 포맷터 한 번 — 두 번 변환하지 않는다")
        XCTAssertEqual(r.temperatureText, UnitConversion.formatTemp(21.3, unit: .fahrenheit))
    }

    func testP2_elapsedText() {
        XCTAssertEqual(DatumProfileModel.elapsedText(seconds: 0), "0:00")
        XCTAssertEqual(DatumProfileModel.elapsedText(seconds: 59), "0:59")
        XCTAssertEqual(DatumProfileModel.elapsedText(seconds: 754), "12:34")
        XCTAssertEqual(DatumProfileModel.elapsedText(seconds: 3725), "1:02:05")
        XCTAssertEqual(DatumProfileModel.elapsedText(seconds: -5), "0:00")
    }

    // MARK: - P3 빈 구간

    func testP3_temperatureRunsBreakAtSamplesWithoutTemperature() {
        let p = [DepthProfilePoint(t: 0, depth: 0, temp: 24, hr: nil),
                 DepthProfilePoint(t: 10, depth: 3, temp: 23, hr: nil),
                 DepthProfilePoint(t: 20, depth: 6, temp: nil, hr: nil),
                 DepthProfilePoint(t: 30, depth: 9, temp: nil, hr: nil),
                 DepthProfilePoint(t: 40, depth: 6, temp: 21, hr: nil)]
        let runs = DatumProfileModel.temperatureRuns(points(p))
        guard runs.count == 2 else {
            return XCTFail("구간이 \(runs.count)개 — 빈 구간을 잇는 직선은 측정처럼 보인다: \(runs.map { $0.points.map(\.t) })")
        }
        XCTAssertEqual(runs[0].points.map(\.t), [0, 10])
        XCTAssertEqual(runs[1].points.map(\.t), [40], "앞뒤가 빈 단독 샘플은 자기 구간(점)으로 남는다")
        XCTAssertTrue(runs.allSatisfy { $0.points.allSatisfy { $0.temperatureDisplay != nil } })
        XCTAssertEqual(Set(runs.map(\.id)).count, runs.count, "구간마다 다른 계열 id — 같은 id면 Charts가 이어 그린다")
    }

    func testP3_readoutInAGapShowsNoTemperature() throws {
        let p = [DepthProfilePoint(t: 0, depth: 0, temp: 24, hr: nil),
                 DepthProfilePoint(t: 60, depth: 10, temp: nil, hr: nil),
                 DepthProfilePoint(t: 120, depth: 12, temp: 20, hr: nil)]
        let r = try XCTUnwrap(DatumProfileModel.readout(atMinutes: 1, points: points(p), profile: p,
                                                        depthUnit: .meters, temperatureUnit: .celsius))
        XCTAssertEqual(r.t, 60)
        XCTAssertNil(r.temperatureText, "이웃 샘플의 수온으로 채우지 않는다")
        XCTAssertNil(r.temperatureDisplay)
        XCTAssertEqual(r.depthText, UnitConversion.formatDepth(10, unit: .meters))
    }

    // MARK: - P4 눈금·범위

    func testP4_scaleComesFromThePlottedSamplesInTheUserUnit() throws {
        // 로그 요약(10–30 °C)과 샘플(17–25 °C)이 다르다 — 눈금은 그린 선의 범위를 말해야 한다.
        let p = [DepthProfilePoint(t: 0, depth: 0, temp: 25, hr: nil),
                 DepthProfilePoint(t: 60, depth: 18, temp: 17, hr: nil),
                 DepthProfilePoint(t: 120, depth: 5, temp: 22, hr: nil)]
        guard case .chart(let c) = DatumProfileModel.temperatureStrip(profile: p, logHasTemperature: true,
                                                                        temperatureUnit: .celsius) else {
            return XCTFail("수온 샘플이 있으면 띠를 그린다")
        }
        XCTAssertEqual(c.minDisplay, 17)
        XCTAssertEqual(c.maxDisplay, 25)
        XCTAssertEqual(c.tickValues, [17, 25])
        XCTAssertEqual(c.tickLabels, [UnitConversion.formatTemp(17, unit: .celsius, fractionDigits: 0),
                                      UnitConversion.formatTemp(25, unit: .celsius, fractionDigits: 0)])
        XCTAssertTrue(c.tickLabels.allSatisfy { $0.hasSuffix("°C") }, "범위 라벨에 단위 기호가 붙어야 한다")
        XCTAssertLessThan(c.domain.lowerBound, 17)
        XCTAssertGreaterThan(c.domain.upperBound, 25)

        guard case .chart(let f) = DatumProfileModel.temperatureStrip(profile: p, logHasTemperature: true,
                                                                        temperatureUnit: .fahrenheit) else {
            return XCTFail()
        }
        XCTAssertEqual(f.minDisplay, 62.6, accuracy: 1e-9)
        XCTAssertEqual(f.maxDisplay, 77, accuracy: 1e-9)
        XCTAssertEqual(f.tickValues.count, 2)
        XCTAssertTrue(f.tickLabels.allSatisfy { $0.hasSuffix("°F") })
        XCTAssertEqual(f.tickLabels, [UnitConversion.formatTemp(17, unit: .fahrenheit, fractionDigits: 0),
                                      UnitConversion.formatTemp(25, unit: .fahrenheit, fractionDigits: 0)])
        XCTAssertTrue(f.domain.contains(62.6) && f.domain.contains(77))
    }

    func testP4_closeMinMaxGetADecimalAndAFlatRecordGetsOneLabel() throws {
        let close = [DepthProfilePoint(t: 0, depth: 0, temp: 23.2, hr: nil),
                     DepthProfilePoint(t: 60, depth: 9, temp: 23.4, hr: nil)]
        guard case .chart(let c) = DatumProfileModel.temperatureStrip(profile: close, logHasTemperature: true,
                                                                        temperatureUnit: .celsius) else { return XCTFail() }
        XCTAssertEqual(c.tickLabels, [UnitConversion.formatTemp(23.2, unit: .celsius, fractionDigits: 1),
                                      UnitConversion.formatTemp(23.4, unit: .celsius, fractionDigits: 1)],
                       "정수로 같아지는 서로 다른 최저·최고는 소수 한 자리로 — 같은 글자 두 개는 범위를 말하지 못한다")
        XCTAssertEqual(Set(c.tickLabels).count, 2, "최저·최고 라벨이 서로 달라야 한다")

        let flat = [DepthProfilePoint(t: 0, depth: 0, temp: 22, hr: nil),
                    DepthProfilePoint(t: 60, depth: 9, temp: 22, hr: nil)]
        guard case .chart(let f) = DatumProfileModel.temperatureStrip(profile: flat, logHasTemperature: true,
                                                                        temperatureUnit: .celsius) else { return XCTFail() }
        XCTAssertEqual(f.tickValues, [22])
        XCTAssertEqual(f.tickLabels.count, 1)
        XCTAssertLessThan(f.domain.lowerBound, 22)
        XCTAssertGreaterThan(f.domain.upperBound, 22)
    }

    // MARK: - P5 샘플 없음

    func testP5_noTemperatureSamplesHideTheStrip() {
        // routeSamples에서 온 프로필 — 수온이 없다(LogProfileSource가 temp: nil로 만든다).
        let route = (0..<60).map { DiveRouteSample(t: $0 * 2, heading: 0, depth: Double($0) / 10, dx: 0, dy: 0, activity: 0) }
        let fromRoute = LogProfileSource.points(reportProfile: nil, routeSamples: route) ?? []
        XCTAssertFalse(fromRoute.isEmpty)
        XCTAssertEqual(DatumProfileModel.temperatureStrip(profile: fromRoute, logHasTemperature: true,
                                                          temperatureUnit: .celsius), .noSamples)
        XCTAssertEqual(DatumProfileModel.temperatureStrip(profile: [], logHasTemperature: true,
                                                          temperatureUnit: .celsius), .noSamples)
        // 종전 게이트와 같다 — 로그 요약에 수온이 없으면 샘플 수온도 쓰지 않는다.
        let withTemp = [DepthProfilePoint(t: 0, depth: 1, temp: 22, hr: nil)]
        XCTAssertEqual(DatumProfileModel.temperatureStrip(profile: withTemp, logHasTemperature: false,
                                                          temperatureUnit: .celsius), .noSamples)
        XCTAssertNotEqual(DatumProfileModel.temperatureStrip(profile: withTemp, logHasTemperature: true,
                                                             temperatureUnit: .celsius), .noSamples)
    }

    // MARK: - P6 공유 x축, 이중 축 없음

    func testP6_bothChartsShareOneTimeDomainThatCoversTheCurveAndTheDive() {
        let p = watchLikeProfile(durationSec: 2701)          // 마지막 샘플 t 2700
        let pts = points(p)
        let a = DatumProfileModel.xDomainMinutes(points: pts, duration: 2760)
        XCTAssertEqual(a.lowerBound, 0)
        XCTAssertEqual(a.upperBound, 46, accuracy: 1e-9, "로그 시간이 더 길면 그 끝까지 — 다이브 시간이 잘리지 않는다")
        let b = DatumProfileModel.xDomainMinutes(points: pts, duration: 1200)
        XCTAssertEqual(b.upperBound, 45, accuracy: 1e-9, "샘플이 더 길면 곡선 끝까지 — 곡선이 잘리지 않는다")
        let c = DatumProfileModel.xDomainMinutes(points: [], duration: .nan)
        XCTAssertGreaterThan(c.upperBound, c.lowerBound, "빈 입력에도 폭이 0인 도메인을 만들지 않는다")
    }

    func testP6_theDatumChartHasNoDualAxisAndBothChartsShareDomainAndSelection() throws {
        let src = compact(try source("DiveComputer/DatumProfileChart.swift"))
        XCTAssertFalse(src.contains("mapTempToDepthScale"), "수온을 수심 스케일에 매핑하는 이중 축이 돌아왔다")
        XCTAssertEqual(src.components(separatedBy: ".chartXScale(domain: xDomain)").count - 1, 2,
                       "수심 차트와 수온 띠가 같은 x 도메인을 써야 한다")
        XCTAssertEqual(src.components(separatedBy: ".chartXSelection(value: $selectedMinutes)").count - 1, 2,
                       "두 차트가 한 선택 상태를 공유해야 룰과 판독이 같은 시각을 가리킨다")
        XCTAssertTrue(src.contains("AxisMarks(position: .leading, values: scale.tickValues)"),
                      "수온 띠 눈금은 실제 최저·최고여야 한다")
        XCTAssertTrue(src.contains("series: .value(\"run\", run.id)"), "수온 선은 구간마다 끊어 그려야 한다")
        // x는 샘플 시각(분)에서만 — 인덱스를 x로 쓰는 경로가 없어야 한다.
        XCTAssertFalse(src.contains(".indices"))
        XCTAssertFalse(src.contains("enumerated()) {"))
        let xValues = src.components(separatedBy: ".value(\"log.time\".localized, ").dropFirst()
            .map { String($0.prefix(while: { $0 != ")" })) }
        XCTAssertFalse(xValues.isEmpty)
        XCTAssertTrue(xValues.allSatisfy { ["p.minutes", "r.minutes", "mark.seconds / 60.0"].contains($0) },
                      "x 값이 샘플 시각이 아닌 곳이 있다: \(xValues)")
        // 계산 엔진·저장 모델을 부르지 않는다(표시 전용 레인).
        for forbidden in ["DecoEngine", "OxygenToxicity", "UserDefaults", "CKRecord", "iPhoneDiveViewModel"] {
            XCTAssertFalse(src.contains(forbidden), "Datum 프로필 차트가 \(forbidden)에 닿았다")
        }
    }

    // MARK: - P7 플래그

    func testP7_detailDrawsTheClassicChartUnlessTheDatumFlagIsOn() throws {
        let raw = try source("DiveComputer/DiveLogDetailView.swift")
        let src = compact(raw)
        // 2.2 on/final에서 의도적으로 바꾼 기대값: 분기 플래그 UIRenewal.phase8Datum → 화면별 플래그 UIRenewal.datumProfileChart.
        XCTAssertTrue(src.contains("@ViewBuilder private var profileChart: some View { if UIRenewal.datumProfileChart, let real = realProfilePoints, !real.isEmpty { datumProfileChart(profile: real) } else { classicProfileChart } }"),
                      "상세 프로필은 프로필 차트 플래그 하나로만 갈려야 한다(꺼지면 종전 차트)")
        // 종전 차트 본문은 그대로 — 범례·이중 축·시간 라벨을 가진 기존 구성.
        let classic = try slice(src, from: "private var classicProfileChart: some View {", to: "private var hasTempData: Bool {")
        XCTAssertTrue(classic.contains("depthChart timeLabels } .premiumCard(.large)"))
        XCTAssertEqual(src.components(separatedBy: "DatumProfileChart(").count - 1, 1, "Datum 차트는 플래그 분기 한 곳에서만")
        // 세 분기(리뉴얼·레거시)가 여전히 profileChart를 부른다 — 섹션 순서 계약(RenewalOwnerDecisionsTests)은 그대로.
        // 끝 앵커는 MARK 주석이라 원문에서 자르고 나서 주석을 지운다.
        let body = compact(try slice(raw, from: "var body: some View {", to: "// MARK: - Header Card"))
        XCTAssertEqual(body.components(separatedBy: "profileChart").count - 1, 2)
        XCTAssertFalse(body.contains("UIRenewal.datum"), "플래그는 차트 안에서 갈린다 — 본문 순서를 건드리지 않는다")
    }

    /// 인자 없는 DEBUG 프로세스는 출시본을 그린다 — 2.2 on/final에서 의도적으로 바꾼 기대값: 출시 구성이 OFF → ON(추가 결정 3).
    func testP7_debugProcessWithoutTheLaunchArgumentDrawsWhatShips() {
        let args = ProcessInfo.processInfo.arguments
        guard !args.contains("-uirLegacy"), !args.contains("-uirDatumOff") else { return }
        XCTAssertTrue(UIRenewal.datumProfileChart)
    }

    // MARK: - P8 문자열

    private static let locales = ["en", "ko", "ja", "zh-Hans", "zh-Hant", "de", "es", "fr", "it", "nl", "pl", "pt-BR", "ru", "tr"]

    func testP8_newStringsExistOnceInEveryLocaleWithMatchingSpecifiers() throws {
        var problems: [String] = []
        for loc in Self.locales {
            let text = try source("DiveComputer/\(loc).lproj/Localizable.strings")
            let dict = try XCTUnwrap(NSDictionary(contentsOf: repoRoot()
                .appendingPathComponent("DiveComputer/\(loc).lproj/Localizable.strings")) as? [String: String], loc)
            for key in ["datum.profile.temp_none", "datum.profile.temp_range_a11y", "datum.profile.at_time_a11y",
                        "datum.profile.elapsed_axis", "datum.profile.temp_gap_a11y"] {
                let n = text.components(separatedBy: "\"\(key)\"").count - 1
                if n != 1 { problems.append("\(loc)/\(key) ×\(n)") }
                guard let v = dict[key], !v.isEmpty else { problems.append("\(loc)/\(key) 비어 있음"); continue }
                if key == "datum.profile.temp_range_a11y" {
                    if !(v.contains("%1$@") && v.contains("%2$@")) { problems.append("\(loc)/\(key) 자리표시자: \(v)") }
                } else if key == "datum.profile.at_time_a11y" {
                    if v.components(separatedBy: "%@").count - 1 != 1 || v.replacingOccurrences(of: "%@", with: "").contains("%") {
                        problems.append("\(loc)/\(key) 자리표시자는 %@ 하나: \(v)")
                    }
                } else if v.contains("%") {
                    problems.append("\(loc)/\(key) 형식 지정자가 있다: \(v)")
                }
                let english = ["datum.profile.temp_none": "No water temperature samples on this profile.",
                               "datum.profile.at_time_a11y": "%@ into the dive",
                               "datum.profile.elapsed_axis": "Elapsed time",
                               "datum.profile.temp_gap_a11y": "not recorded at this time"]
                if loc != "en", let en = english[key], v == en {
                    problems.append("\(loc)/\(key) 영어 그대로")
                }
            }
            let sd = repoRoot().appendingPathComponent("DiveComputer/\(loc).lproj/Localizable.stringsdict")
            if let plural = try? String(contentsOf: sd, encoding: .utf8), plural.contains("datum.profile.") {
                problems.append("\(loc): .strings와 .stringsdict 양쪽에 있다")
            }
        }
        XCTAssertTrue(problems.isEmpty, "\(problems)")
    }

    // MARK: - P9 대비

    private func rgb(_ color: Color, dark: Bool) -> (CGFloat, CGFloat, CGFloat) {
        let ui = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b)
    }

    private func contrast(_ a: (CGFloat, CGFloat, CGFloat), _ b: (CGFloat, CGFloat, CGFloat)) -> CGFloat {
        func f(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        func l(_ c: (CGFloat, CGFloat, CGFloat)) -> CGFloat { 0.2126 * f(c.0) + 0.7152 * f(c.1) + 0.0722 * f(c.2) }
        let la = l(a), lb = l(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    func testP9_bothInksAreVisibleOnTheCardInBothAppearances() {
        var failures: [String] = []
        for (name, ink) in [("depth", DatumProfileInk.depth), ("temperature", DatumProfileInk.temperature)] {
            for dark in [false, true] {
                let ratio = contrast(rgb(ink, dark: dark), rgb(DiveColors.iphoneCard, dark: dark))
                if ratio < 3.0 { failures.append(String(format: "%@ [%@] %.2f:1", name, dark ? "dark" : "light", Double(ratio))) }
            }
        }
        XCTAssertTrue(failures.isEmpty, "차트 선이 카드 위에서 그래픽 최소 대비(3:1) 미달: \(failures)")
    }

    // MARK: - P10 두 차트의 플롯 정렬

    /// 두 Chart의 y축 라벨은 모두 `axisLabel(`을 거쳐야 한다 — 그 안의 `.frame(width: axisLabelWidth)`가 두 라벨 열을 같은
    ///   폭으로 만들어 플롯 영역의 x(와 스크럽 룰)가 맞는다. 한쪽이 `Text(`를 직접 쓰면 라벨 고유 폭(약 34pt)으로 줄어
    ///   44pt인 쪽과 룰이 약 10pt 어긋나지만, 다른 테스트는 모두 녹색이었다(2026-09-27 리뷰 변이).
    func testP10_bothYAxesUseTheSharedLabelColumnSoThePlotsLineUp() throws {
        let src = compact(try source("DiveComputer/DatumProfileChart.swift"))
        let yAxes = src.components(separatedBy: ".chartYAxis {").dropFirst()
            .map { String($0.components(separatedBy: ".chartXAxis").first ?? "") }
        XCTAssertEqual(yAxes.count, 2, "y축이 수심 차트·수온 띠 둘이어야 한다")
        for (i, axis) in yAxes.enumerated() {
            let labels = axis.components(separatedBy: "AxisValueLabel {").dropFirst()
            XCTAssertFalse(labels.isEmpty, "y축 \(i)에 AxisValueLabel이 없다")
            for label in labels {
                XCTAssertTrue(label.contains("axisLabel("), "y축 \(i)의 라벨이 공용 라벨 열(axisLabel)을 거치지 않는다")
                XCTAssertFalse(label.contains("Text("), "y축 \(i)의 라벨이 Text를 직접 그린다 — 라벨 고유 폭이 되어 플롯 x가 어긋난다")
            }
        }
        // axisLabelWidth는 라벨 열의 frame 한 곳에서만 폭을 정한다(시간축 폭 판정이 읽기만 하는 것은 별개).
        XCTAssertEqual(src.components(separatedBy: ".frame(width: axisLabelWidth").count - 1, 1,
                       "라벨 열 폭을 정하는 frame은 axisLabel 안 한 곳뿐이어야 한다")
        XCTAssertEqual(src.components(separatedBy: "private var axisLabelWidth").count - 1, 1)
        let helper = try slice(src, from: "private func axisLabel(_ text: String) -> some View {",
                               to: "private struct DatumChartAXDescriptor")
        XCTAssertTrue(helper.contains(".frame(width: axisLabelWidth, alignment: .trailing)"),
                      "공용 라벨 열이 고정 폭을 잃었다 — 두 차트가 각자 라벨 폭을 쓴다")
        XCTAssertTrue(src.contains("@ScaledMetric(relativeTo: .caption2) private var axisLabelWidth: CGFloat"),
                      "라벨 열 폭은 글자 크기를 따라야 한다(큰 글자에서 라벨이 잘리지 않게)")
    }

    // MARK: - P11 공용 토큰과 같은 값

    private func hex(_ color: Color, dark: Bool, high: Bool) -> String {
        let traits = UITraitCollection { t in
            t.userInterfaceStyle = dark ? .dark : .light
            t.accessibilityContrast = high ? .high : .normal
        }
        let ui = UIColor(color).resolvedColor(with: traits)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X@%.2f", Int((r * 255).rounded()), Int((g * 255).rounded()),
                      Int((b * 255).rounded()), Double(a))
    }

    /// 값은 datum/foundation 레인의 `Assets.xcassets/Datum/{DatumAccent,DatumInkTemp,DatumLineDatum}.colorset` 네 변형
    ///   (라이트 / 다크 / 라이트 고대비 / 다크 고대비). 통합 때 DatumProfileInk를 `Datum.Color.*` 별칭으로 바꾸면 이 테스트가
    ///   그대로 통과해야 한다 — 통과하지 않으면 두 레인의 액센트가 서로 다른 것이다(§1.1 '액센트 하나').
    func testP11_inksMatchTheSharedDatumTokensInAllFourVariants() {
        let table: [(String, Color, [String])] = [
            ("accent → series.depth", DatumProfileInk.depth, ["#0B6BB8@1.00", "#4BA3EC@1.00", "#084F8C@1.00", "#7FC2F5@1.00"]),
            ("ink.temp", DatumProfileInk.temperature, ["#0F7A6D@1.00", "#5EC8B8@1.00", "#0A5750@1.00", "#86DACD@1.00"]),
            ("line.datum", DatumProfileInk.datumLine, ["#0B1219@0.45", "#FFFFFF@0.45", "#0B1219@0.70", "#FFFFFF@0.70"]),
        ]
        for (name, ink, expected) in table {
            let got = [hex(ink, dark: false, high: false), hex(ink, dark: true, high: false),
                       hex(ink, dark: false, high: true), hex(ink, dark: true, high: true)]
            XCTAssertEqual(got, expected, "\(name)이 공용 Datum 토큰 값과 다르다")
        }
    }

    // MARK: - P12 시간축

    func testP12_timeTicksStayFewAndAccessibilitySizesShowTheStartAndTheEnd() {
        XCTAssertEqual(DatumProfileModel.timeTicks(domain: 0...46, accessibilitySize: false), [0, 10, 20, 30, 40])
        XCTAssertEqual(DatumProfileModel.timeTicks(domain: 0...40, accessibilitySize: false), [0, 10, 20, 30, 40])
        XCTAssertEqual(DatumProfileModel.timeTicks(domain: 0...90, accessibilitySize: false), [0, 20, 40, 60, 80])
        XCTAssertEqual(DatumProfileModel.timeTicks(domain: 0...3, accessibilitySize: false), [0, 1, 2, 3])
        XCTAssertEqual(DatumProfileModel.timeTicks(domain: 0...46, accessibilitySize: true), [0, 46],
                       "접근성 크기에서는 처음(0:00)과 다이브 끝 — 큰 라벨 셋은 플롯 폭에 들어가지 않는다")
        XCTAssertEqual(DatumProfileModel.timeTicks(domain: 0...46, accessibilitySize: true, bothEndsFit: false), [46],
                       "둘도 안 들어가면 끝 하나 — .greedy에 맡기면 0:00이 남고 다이브 길이가 사라진다(AX5 캡처)")
        XCTAssertEqual(DatumProfileModel.timeTicks(domain: 0...46, accessibilitySize: false, bothEndsFit: false),
                       [0, 10, 20, 30, 40], "보통 크기는 처음·끝 판정과 무관하다")
        let tiny = DatumProfileModel.timeTicks(domain: 0...(1.0 / 60), accessibilitySize: false)
        XCTAssertEqual(tiny, [0, 1.0 / 60], "눈금 간격보다 짧은 기록도 처음과 끝은 있다")
        for domain in [0.0...0.5, 0...7, 0...46, 0...95, 0...180, 0...600] {
            for ax in [false, true] {
                let t = DatumProfileModel.timeTicks(domain: domain, accessibilitySize: ax)
                XCTAssertLessThanOrEqual(t.count, ax ? 2 : 5, "\(domain) ax=\(ax): \(t)")
                XCTAssertGreaterThanOrEqual(t.count, 2, "\(domain) ax=\(ax): \(t)")
                XCTAssertEqual(t.first, domain.lowerBound)
                XCTAssertTrue(t.allSatisfy { domain.contains($0) }, "도메인 밖 눈금: \(t)")
                XCTAssertEqual(t, t.sorted())
            }
        }
    }

    func testP12_bothEndLabelsAreKeptOnlyWhenTheyFitTheMeasuredPlotWidth() {
        XCTAssertTrue(DatumProfileModel.endLabelsFit(startLabelWidth: 60, endLabelWidth: 80, plotWidth: 148))
        XCTAssertFalse(DatumProfileModel.endLabelsFit(startLabelWidth: 60, endLabelWidth: 80, plotWidth: 147))
        XCTAssertTrue(DatumProfileModel.endLabelsFit(startLabelWidth: 60, endLabelWidth: 80, plotWidth: 0),
                      "플롯 폭을 모르는 첫 배치는 들어간다고 본다(겹치면 .greedy가 숨긴다)")
        // 폭은 라벨과 같은 글꼴을 런타임 UIFont로 잰다 — 글자 크기가 커지면 넓어진다.
        let large = DatumProfileModel.timeLabelWidth("46:00", dynamicTypeSize: .large)
        let ax3 = DatumProfileModel.timeLabelWidth("46:00", dynamicTypeSize: .accessibility3)
        let ax5 = DatumProfileModel.timeLabelWidth("46:00", dynamicTypeSize: .accessibility5)
        XCTAssertGreaterThan(large, 0)
        XCTAssertLessThan(large, ax3)
        XCTAssertLessThan(ax3, ax5)
        XCTAssertEqual(DatumProfileModel.timeLabelWidth("11:11", dynamicTypeSize: .large),
                       DatumProfileModel.timeLabelWidth("40:08", dynamicTypeSize: .large), accuracy: 0.5,
                       "숫자는 고정폭 — 라벨 폭이 값에 따라 흔들리지 않는다")
    }

    func testP12_startAndEndLabelsGrowInwardSoTheyStayInsideTheCard() throws {
        let d = 0.0...46.0
        XCTAssertEqual(DatumProfileModel.timeTickAnchor(minutes: 0, domain: d), .leading)
        XCTAssertEqual(DatumProfileModel.timeTickAnchor(minutes: 46, domain: d), .trailing)
        XCTAssertEqual(DatumProfileModel.timeTickAnchor(minutes: 20, domain: d), .center)
        XCTAssertEqual(DatumProfileModel.timeTickAnchor(minutes: 40, domain: d), .center,
                       "끝이 아닌 눈금은 가운데 — 끝 쪽으로 붙이면 라벨이 눈금 왼쪽에 매달려 다른 시각처럼 읽힌다")
        XCTAssertEqual(DatumProfileModel.timeTickAnchor(minutes: 40, domain: 0...40), .trailing)
        let src = compact(try source("DiveComputer/DatumProfileChart.swift"))
        let axis = try slice(src, from: "private func timeAxis(xDomain: ClosedRange<Double>) -> some AxisContent {",
                             to: "private static func labelAnchor")
        XCTAssertTrue(axis.contains("DatumProfileModel.timeTicks(domain: xDomain, accessibilitySize: dynamicTypeSize.isAccessibilitySize, bothEndsFit: endLabelsFit(xDomain))"))
        let fit = try slice(src, from: "private func endLabelsFit(_ xDomain: ClosedRange<Double>) -> Bool {",
                            to: "private static func labelAnchor")
        XCTAssertTrue(fit.contains("DatumProfileModel.endLabelsFit(startLabelWidth: width(xDomain.lowerBound), endLabelWidth: width(xDomain.upperBound), plotWidth: chartWidth > 0 ? chartWidth - axisLabelWidth - yAxisLabelGap : 0)"))
        XCTAssertTrue(src.contains(".onGeometryChange(for: CGFloat.self) { $0.size.width } action: { chartWidth = $0 }"))
        XCTAssertTrue(axis.contains("AxisValueLabel(anchor: Self.labelAnchor(DatumProfileModel.timeTickAnchor(minutes: minutes, domain: xDomain)), collisionResolution: .greedy)"))
        XCTAssertTrue(axis.contains(".fixedSize()"), "시간 라벨은 잘리지 않아야 한다(겹치면 숨김, 자르지 않음)")
        let mapping = try slice(src, from: "private static func labelAnchor", to: "private func axisLabel")
        XCTAssertTrue(mapping.contains("case .leading: return .topLeading"))
        XCTAssertTrue(mapping.contains("case .trailing: return .topTrailing"))
        XCTAssertTrue(mapping.contains("case .center: return .top"))
        XCTAssertEqual(src.components(separatedBy: ".chartXAxis { timeAxis(xDomain: xDomain) }").count - 1, 2,
                       "두 차트가 같은 시간축 정의를 쓴다")
    }

    // MARK: - P13 VoiceOver

    func testP13_readoutVoiceOverNamesEachSeriesAndSpeaksATemperatureGap() throws {
        let p = [DepthProfilePoint(t: 0, depth: 0, temp: 24, hr: nil),
                 DepthProfilePoint(t: 60, depth: 10, temp: nil, hr: nil),
                 DepthProfilePoint(t: 120, depth: 12, temp: 20.4, hr: nil)]
        let pts = points(p)
        let gap = try XCTUnwrap(DatumProfileModel.readout(atMinutes: 1, points: pts, profile: p,
                                                          depthUnit: .meters, temperatureUnit: .celsius))
        let g = DatumProfileModel.readoutAccessibilityText(gap, showsTemperature: true)
        XCTAssertTrue(g.contains(String(format: "datum.profile.at_time_a11y".localized, "1:00")), g)
        XCTAssertTrue(g.contains("\("field.depth".localized) \(UnitConversion.formatDepth(10, unit: .meters))"), g)
        XCTAssertTrue(g.contains("\("log.water_temp".localized) \("datum.profile.temp_gap_a11y".localized)"),
                      "빈 구간은 계열 이름과 함께 '기록 없음'으로 읽어야 한다: \(g)")
        XCTAssertFalse(g.contains("—"), "VoiceOver가 대시를 읽으면 무엇의 값인지 들리지 않는다: \(g)")
        XCTAssertNotEqual("datum.profile.temp_gap_a11y".localized, "datum.profile.temp_gap_a11y", "키가 번역돼 있어야 한다")

        let measured = try XCTUnwrap(DatumProfileModel.readout(atMinutes: 2, points: pts, profile: p,
                                                               depthUnit: .feet, temperatureUnit: .fahrenheit))
        let m = DatumProfileModel.readoutAccessibilityText(measured, showsTemperature: true)
        XCTAssertTrue(m.contains("\("field.depth".localized) \(UnitConversion.formatDepth(12, unit: .feet))"), m)
        XCTAssertTrue(m.contains("\("log.water_temp".localized) \(UnitConversion.formatTemp(20.4, unit: .fahrenheit))"), m)
        let noStrip = DatumProfileModel.readoutAccessibilityText(measured, showsTemperature: false)
        XCTAssertFalse(noStrip.contains("log.water_temp".localized), "띠가 없으면 수온을 읽지 않는다: \(noStrip)")

        // 판독 줄은 이 문장으로 읽힌다 — 선 샘플이 빠지는 '.combine'이 아니다.
        let src = compact(try source("DiveComputer/DatumProfileChart.swift"))
        let row = try slice(src, from: "private func readoutRow(", to: "private func readoutTime(")
        XCTAssertTrue(row.contains("DatumProfileModel.readoutAccessibilityText($0, showsTemperature: showsTemperature)"))
        XCTAssertFalse(row.contains(".accessibilityElement(children: .combine)"))
    }

    func testP13_audioGraphsPlaceSamplesByTimeAndLeaveTemperatureGapsEmpty() throws {
        let p = watchLikeProfile(durationSec: 5400)
        let pts = points(p)
        let ds = DatumProfileModel.depthAudioSeries(pts)
        XCTAssertEqual(ds.name, "field.depth".localized)
        XCTAssertTrue(ds.isContinuous)
        XCTAssertEqual(ds.points.count, pts.count)
        XCTAssertEqual(ds.points.map(\.minutes), pts.map(\.minutes))
        XCTAssertEqual(ds.points[pts.count / 2].minutes, 60, accuracy: 1e-9, "오디오 그래프도 인덱스가 아니라 샘플 시각(분)에 점을 둔다")
        XCTAssertEqual(ds.points[pts.count / 2].value, 36.0, accuracy: 1e-9, "y는 저장 단위(m) — 표시 단위를 되돌려 변환하지 않는다")

        let xDomain = DatumProfileModel.xDomainMinutes(points: pts, duration: 5400)
        let depth = DatumProfileModel.depthChartDescriptor(points: pts, xDomain: xDomain, depthUnit: .feet,
                                                           title: "t", summary: "s")
        XCTAssertEqual(depth.series.count, 1)
        XCTAssertEqual(depth.series.first?.name, "field.depth".localized)
        XCTAssertEqual(depth.series.first?.dataPoints.count, pts.count)
        let y = try XCTUnwrap(depth.yAxis)
        XCTAssertEqual(y.valueDescriptionProvider(18.4), UnitConversion.formatDepth(18.4, unit: .feet),
                       "값 읽기는 사용자 단위 — 제품 포맷터 한 번")
        let x = try XCTUnwrap(depth.xAxis as? AXNumericDataAxisDescriptor)
        XCTAssertEqual(x.title, "datum.profile.elapsed_axis".localized)
        XCTAssertEqual(x.valueDescriptionProvider(12.5), "12:30")
        XCTAssertEqual(x.range, xDomain, "오디오 그래프의 x 범위는 두 차트가 공유하는 도메인")

        let g = [DepthProfilePoint(t: 0, depth: 0, temp: 24, hr: nil),
                 DepthProfilePoint(t: 60, depth: 10, temp: nil, hr: nil),
                 DepthProfilePoint(t: 90, depth: 11, temp: nil, hr: nil),
                 DepthProfilePoint(t: 120, depth: 12, temp: 20, hr: nil)]
        let gp = points(g, temp: .fahrenheit)
        let ts = DatumProfileModel.temperatureAudioSeries(gp)
        XCTAssertEqual(ts.name, "log.water_temp".localized)
        XCTAssertEqual(ts.points, [.init(minutes: 0, value: 24), .init(minutes: 2, value: 20)],
                       "수온이 없는 샘플은 점이 되지 않는다(0이나 이웃 값으로 채우지 않는다), 값은 저장 단위(°C)")
        XCTAssertFalse(ts.isContinuous, "빈 구간이 있으면 연속 계열이 아니다 — 오디오 그래프가 빈 구간을 잇지 않게")
        let temp = DatumProfileModel.temperatureChartDescriptor(points: gp, xDomain: 0...2, temperatureUnit: .fahrenheit,
                                                                title: "t", summary: "s")
        XCTAssertEqual(temp.series.first?.dataPoints.count, 2)
        XCTAssertEqual(temp.series.first?.isContinuous, false)
        XCTAssertEqual(try XCTUnwrap(temp.yAxis).valueDescriptionProvider(20), UnitConversion.formatTemp(20, unit: .fahrenheit))
        XCTAssertTrue(DatumProfileModel.temperatureAudioSeries(points(watchLikeProfile(durationSec: 600))).isContinuous)

        // 두 차트 모두 이 설명을 단다.
        let src = compact(try source("DiveComputer/DatumProfileChart.swift"))
        XCTAssertEqual(src.components(separatedBy: ".accessibilityChartDescriptor(DatumChartAXDescriptor {").count - 1, 2)
        XCTAssertTrue(src.contains("DatumProfileModel.depthChartDescriptor(points: pts,"))
        XCTAssertTrue(src.contains("DatumProfileModel.temperatureChartDescriptor(points: points,"))
        // 설명의 점은 위에서 확인한 계열 값 그대로다.
        XCTAssertTrue(src.contains("dataPoints: s.points.map { AXDataPoint(x: $0.minutes, y: $0.value) }"))
        XCTAssertTrue(src.contains("let series = depthAudioSeries(points)"))
        XCTAssertTrue(src.contains("let series = temperatureAudioSeries(points)"))
    }
}
