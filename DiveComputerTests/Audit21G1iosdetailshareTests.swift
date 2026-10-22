//
//  Audit21G1iosdetailshareTests.swift
//  DiveComputerTests
//
//  v2.1 (2026-09-22, 전체 점검) — G1: 로그 상세 · 공유 카드 · 공유 미리보기.
//
//  고친 것(찾은 번호):
//   F26 상세 수심 차트가 리포트만 읽어, 1 Hz routeSamples가 있는 로그에 "샘플이 기록되지 않았다"를 찍었다.
//   F27 편집 시트의 버디·메모를 어떤 화면도 그리지 않았다.
//   F28 공유 카드가 프리다이브에 스쿠버 V 합성 곡선을 그렸고, STA/DYN은 빈 띠를 남겼다.
//   F29 DYN/DNF의 헤더·포스터 히어로가 풀 바닥 수심이었다(거리는 포스터 어디에도 없었다).
//   F30 STA 표의 '정지' 열이 모든 행에서 "—"였다.
//   F31 log.time이 es/fr/it/ja/pt-BR에서 '시각'(Hora/Heure/Ora/時刻)으로 번역돼 있었다.
//   F33 공유 카드가 수온 출처 헤지·압력 값을 잘랐다.
//   F34 공유 카드가 다이버가 입력한 SPG 압력을 '추정'으로 적고 SAC 헤지를 두 번 찍었다.
//   F35 공유 미리보기의 토글 절반이 아무것도 바꾸지 않았고 '항상 표시' 문구가 STA/DYN에서 거짓이었다.
//   F36 경로 인사이트 카드 라벨이 잘렸다(pt-BR 'COMPRIMENTO DO TR…').
//   F38 공유 카드 대문자화가 로케일을 무시했다(튀르키예어 İ), 구 로그에 영어 'Scuba'.
//   F39 로그 상세 AI 카드가 합성 리포트의 생성 요약을 그렸다.
//   F105 흰 글자를 올린 채움(지도 수온 칩·입출수 태그·모드 배지)이 다크 모드에서 1.8–2.3:1이었다.
//
//  뷰 트리는 테스트에서 볼 수 없으므로 판정은 순수 함수로 빼서 표로 고정하고, 배선은 소스 계약으로 고정한다.
//  글자 폭은 UIFont로 실측한다(em 근사 모델 금지).
//

import XCTest
import SwiftUI
import UIKit
@testable import DiveComputer

@MainActor
final class Audit21G1iosdetailshareTests: XCTestCase {

    // MARK: - 픽스처

    private func scubaLog(maxDepth: Double = 18, avgDepth: Double = 12, duration: TimeInterval = 2400,
                          avgSAC: Double = 18.6, startBar: Double = 200, endBar: Double = 60) -> DiveLog {
        DiveLog(date: Date(timeIntervalSince1970: 1_780_000_000), maxDepth: maxDepth, avgDepth: avgDepth,
                duration: duration, avgSAC: avgSAC, startBar: startBar, endBar: endBar,
                tankConfig: TankConfig(), diveMode: .scuba)
    }

    private func freediveLog(tag: String?, maxDepth: Double, subs: [FreediveSubDive]) -> DiveLog {
        var log = DiveLog(date: Date(timeIntervalSince1970: 1_780_000_000), maxDepth: maxDepth, avgDepth: 0,
                          duration: subs.reduce(0) { $0 + $1.duration }, avgSAC: 0, startBar: 0, endBar: 0,
                          tankConfig: TankConfig(), diveMode: .freedive)
        log.freediveDiscipline = tag
        log.freediveSubDives = subs
        return log
    }

    private func routeSamples(count: Int, stride step: Int = 1) -> [DiveRouteSample] {
        (0..<count).map { i in
            DiveRouteSample(t: i * step, heading: 0, depth: Double(i % 30), dx: 0, dy: 0, activity: 0)
        }
    }

    private func report(profile: [DepthProfilePoint]?) -> DiveReport {
        DiveReport(
            diveDate: Date(timeIntervalSince1970: 1_780_000_000),
            diveScore: 92, summary: "persisted", stressZones: [], sacProfiles: [], riskTimeline: [],
            recommendations: [],
            comparison: DiveComparison(sacVsAvg: 0, hrVsAvg: 0, maxDepthVsAvg: 0, durationVsAvg: 0),
            maxDepth: 18.5, duration: 2400, avgHR: 0, maxHR: 0,
            depthProfile: profile
        )
    }

    private static let locales = ["en", "ko", "de", "es", "fr", "it", "ja", "nl", "pl",
                                  "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    // MARK: - 소스·문자열 헬퍼 (#filePath는 헬퍼에만 — test 메서드에 달면 XCTest가 발견하지 못한다)

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }

    /// 주석 줄을 지우고 공백을 하나로 접는다.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func slice(_ s: String, from: String, to: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: from), "시작 앵커 없음: \(from)")
        let b = try XCTUnwrap(s.range(of: to, range: a.upperBound..<s.endIndex), "끝 앵커 없음: \(to)")
        return String(s[a.upperBound..<b.lowerBound])
    }

    private func strings(_ loc: String) throws -> [String: String] {
        let url = repoRoot().appendingPathComponent("DiveComputer/\(loc).lproj/Localizable.strings")
        return try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String], "\(loc) strings 파싱 실패")
    }

    // MARK: - 폰트 실측 (공유 카드는 SF Rounded, ImageRenderer 픽셀 = pt)

    private func rounded(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        guard let d = base.fontDescriptor.withDesign(.rounded) else { return base }
        return UIFont(descriptor: d, size: size)
    }

    private func width(_ text: String, _ font: UIFont, kern: CGFloat = 0) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font, .kern: kern]).width)
    }

    /// 카드 짧은 변 1080 기준 — 사진 워터마크도 폭/짧은 변 비율이 같거나(세로) 더 넓다(가로).
    private let side: CGFloat = 1080
    private var cardContentWidth: CGFloat { side - 2 * side * 0.055 }
    private func mainCellWidth(_ n: Int) -> CGFloat { (cardContentWidth - CGFloat(n - 1)) / CGFloat(n) }
    private var mainLabelFont: UIFont { rounded(side * 0.011, .bold) }
    private var mainLabelKern: CGFloat { side * 0.0014 }

    // MARK: - F26 상세 수심 차트 출처

    func testF26_routeSamplesBecomeTheProfileWhenTheReportHasNone() throws {
        let samples = routeSamples(count: 60)
        let points = try XCTUnwrap(LogProfileSource.points(reportProfile: nil, routeSamples: samples),
                                   "리포트가 없으면 로그 자신의 routeSamples로 그려야 한다 — 실측 트랙이 있는데 '기록 안 됨'을 찍는다")
        XCTAssertEqual(points.count, 60)
        XCTAssertEqual(points.map(\.t), samples.map(\.t))
        XCTAssertEqual(points.map(\.depth), samples.map(\.depth))
        XCTAssertTrue(points.allSatisfy { $0.temp == nil && $0.hr == nil }, "routeSamples에는 수온·심박이 없다 — 지어내지 않는다")

        // 합성 리포트(depthProfile nil)와 빈 배열 모두 routeSamples로 넘어간다.
        XCTAssertNotNil(LogProfileSource.points(reportProfile: [], routeSamples: samples))
    }

    func testF26_measuredReportProfileStillWins() throws {
        let measured = [DepthProfilePoint(t: 0, depth: 0, temp: 24, hr: 80),
                        DepthProfilePoint(t: 10, depth: 5, temp: 23, hr: 90)]
        let points = try XCTUnwrap(LogProfileSource.points(reportProfile: measured, routeSamples: routeSamples(count: 60)))
        XCTAssertEqual(points.map(\.t), [0, 10], "실측 리포트(수온 포함)가 있으면 그것이 우선이다")
    }

    func testF26_sparseOrMissingSamplesKeepThePlaceholder() {
        XCTAssertNil(LogProfileSource.points(reportProfile: nil, routeSamples: nil))
        XCTAssertNil(LogProfileSource.points(reportProfile: nil, routeSamples: routeSamples(count: 4)),
                     "공유 카드와 같은 경계 — 5샘플 미만은 곡선이 보간이다")
        XCTAssertEqual(LogProfileSource.minimumRouteSamples, 5)
    }

    /// 워치가 3600을 넘으면 솎으므로 t 간격이 고르지 않다 — 점은 인덱스가 아니라 각 샘플의 t에 놓인다.
    func testF26_longDivesAreDownsampledOnSampleTime() throws {
        let samples = routeSamples(count: 5400, stride: 2)   // t 0…10798
        let points = try XCTUnwrap(LogProfileSource.points(reportProfile: nil, routeSamples: samples))
        XCTAssertLessThanOrEqual(points.count, LogProfileSource.maxPoints + 1)
        XCTAssertEqual(points.first?.t, 0)
        XCTAssertEqual(points.last?.t, samples.last?.t, "마지막 샘플이 빠지면 곡선이 다이브 끝에 닿지 않는다")
        let sampleTimes = Set(samples.map(\.t))
        XCTAssertTrue(points.allSatisfy { sampleTimes.contains($0.t) }, "점의 t가 샘플 시각이 아니다")

        // 내림 간격이면 999개가 999점이 된다 — 상한은 올림 간격으로 지킨다.
        let justUnder = try XCTUnwrap(LogProfileSource.points(reportProfile: nil, routeSamples: routeSamples(count: 999)))
        XCTAssertLessThanOrEqual(justUnder.count, LogProfileSource.maxPoints + 1)
        XCTAssertEqual(justUnder.last?.t, 998)
    }

    /// 프로필이 없으면 수온 범례·축은 거짓이다(종전: hasTempData를 그대로 반환해 빈 칸 옆에 °C 축).
    func testF26_temperatureAxisNeedsAPlottedLine() {
        let withTemp = [DepthProfilePoint(t: 0, depth: 1, temp: 22, hr: nil)]
        let noTemp = [DepthProfilePoint(t: 0, depth: 1, temp: nil, hr: nil)]
        XCTAssertFalse(LogProfileSource.hasPlottableTemperature(profile: nil, logHasTemperature: true))
        XCTAssertFalse(LogProfileSource.hasPlottableTemperature(profile: [], logHasTemperature: true))
        XCTAssertFalse(LogProfileSource.hasPlottableTemperature(profile: noTemp, logHasTemperature: true),
                       "routeSamples 프로필에는 수온 선이 없다")
        XCTAssertFalse(LogProfileSource.hasPlottableTemperature(profile: withTemp, logHasTemperature: false))
        XCTAssertTrue(LogProfileSource.hasPlottableTemperature(profile: withTemp, logHasTemperature: true))
    }

    func testF26_detailChartIsWiredToTheSharedSource() throws {
        let src = compact(try source("DiveComputer/DiveLogDetailView.swift"))
        XCTAssertTrue(src.contains("LogProfileSource.points(reportProfile: viewModel.report(for: log)?.depthProfile, routeSamples: log.routeSamples)"),
                      "상세 차트가 routeSamples를 읽지 않는다")
        XCTAssertTrue(src.contains("LogProfileSource.hasPlottableTemperature(profile: realProfilePoints, logHasTemperature: hasTempData)"))
        XCTAssertFalse(src.contains("guard let real = realProfilePoints, !real.isEmpty else { return hasTempData }"),
                       "프로필이 없을 때 수온 축을 켜던 분기가 돌아왔다")
        // 마커는 실측 차트 안에서만 그려진다 — 이제 routeSamples 로그에서도 보인다.
        let chart = try slice(src, from: "private func realDepthChart(profile: [DepthProfilePoint]) -> some View {",
                              to: "private var syntheticDepthChart: some View {")
        XCTAssertTrue(chart.contains("ForEach(log.markers ?? [])"))
    }

    // MARK: - F27 버디·메모

    func testF27_notesVisibilityTrimsAndPicksTheTitle() {
        var log = scubaLog()
        XCTAssertFalse(LogNotesDisplay.isVisible(log))
        log.buddy = "   \n"
        log.note = "  "
        XCTAssertFalse(LogNotesDisplay.isVisible(log), "공백뿐인 칸은 없는 것이다")
        log.buddy = "  Kim "
        XCTAssertEqual(LogNotesDisplay.buddy(log), "Kim")
        XCTAssertNil(LogNotesDisplay.note(log))
        XCTAssertTrue(LogNotesDisplay.isVisible(log))
        XCTAssertEqual(LogNotesDisplay.sectionTitleKey(log), "log.buddy", "버디 한 줄 위에 '메모' 제목이 서면 안 된다")
        log.note = "Turtle at 12 m\nstrong current"
        XCTAssertEqual(LogNotesDisplay.note(log), "Turtle at 12 m\nstrong current")
        XCTAssertEqual(LogNotesDisplay.sectionTitleKey(log), "log.notes")
    }

    func testF27_notesSectionIsRenderedInEveryBranch() throws {
        let raw = try source("DiveComputer/DiveLogDetailView.swift")
        let body = compact(try slice(raw, from: "var body: some View {", to: "// MARK: - Header Card"))
        XCTAssertEqual(body.components(separatedBy: "logNotesSection").count - 1, 3,
                       "프리다이브·리뉴얼·레거시 세 분기 모두 버디·메모를 그려야 한다")
        let freedive = try slice(body, from: "if mode.isFreedive {", to: "} else if UIRenewal.phase3Provenance {")
        XCTAssertTrue(freedive.contains("freediveSubDiveSection logNotesSection"))
        let renewal = try slice(body, from: "} else if UIRenewal.phase3Provenance {", to: "} else { aiSection")
        XCTAssertTrue(renewal.contains("detailsSection logNotesSection"))
        XCTAssertTrue(renewal.hasPrefix(" profileChart aiSection detailsSection"), "오너 결정 순서(프로파일 → AI → 세부)가 깨졌다")

        let section = compact(try slice(raw, from: "private var logNotesSection: some View {", to: "// MARK: - No-Fly Section"))
        XCTAssertTrue(section.contains("let buddy = LogNotesDisplay.buddy(log)"))
        XCTAssertTrue(section.contains("let note = LogNotesDisplay.note(log)"))
        XCTAssertTrue(section.contains("if buddy != nil || note != nil {"), "빈 로그에 빈 섹션이 그려진다")
        XCTAssertFalse(section.contains(".lineLimit("), "메모는 전문을 보인다 — 줄 수 제한은 잘림이다")
    }

    // MARK: - F28 공유 카드 프로파일

    private func cwtDive(index: Int, maxDepth: Double, samples: [Double]) -> FreediveSubDive {
        FreediveSubDive(index: index, maxDepth: maxDepth, duration: TimeInterval(samples.count - 1),
                        surfaceIntervalBefore: index == 1 ? 0 : 180, depthSamples: samples)
    }

    func testF28_freediveUsesTheDeepestMeasuredDiveNeverTheScubaV() throws {
        let shallow = cwtDive(index: 1, maxDepth: 20, samples: (0...80).map { Double(min($0, 80 - $0)) / 2 })
        let deep = cwtDive(index: 2, maxDepth: 32, samples: (0...128).map { Double(min($0, 128 - $0)) / 2 })
        let log = freediveLog(tag: "CWT", maxDepth: 32, subs: [shallow, deep])
        guard case let .freediveDive(index, maxDepth, span, points) = ShareCardProfileSource.resolve(log) else {
            return XCTFail("CWT 세션은 가장 깊은 잠수의 실측 곡선이어야 한다")
        }
        XCTAssertEqual(index, 2)
        XCTAssertEqual(maxDepth, 32, accuracy: 1e-9)
        XCTAssertEqual(span, 128, accuracy: 1e-9, "시간축은 그 잠수의 길이다(세션 총 잠수시간이 아니다)")
        let sampleSet = Set(deep.depthSamples ?? [])
        XCTAssertTrue(points.allSatisfy { sampleSet.contains($0.depth) }, "실측에 없는 수심이 그려진다")
        XCTAssertFalse(points.contains { $0.depth == 5 && abs($0.x - 0.8) < 0.1 }, "5 m '안전정지' V 합성이 섞였다")
        XCTAssertEqual(points.last?.x ?? 0, 1, accuracy: 1e-9)
    }

    func testF28_freediveWithoutSamplesOrWithoutDepthCollapsesTheChart() {
        let noSamples = freediveLog(tag: "CWT", maxDepth: 32,
                                    subs: [FreediveSubDive(index: 1, maxDepth: 32, duration: 150, surfaceIntervalBefore: 0)])
        XCTAssertEqual(ShareCardProfileSource.resolve(noSamples), .none,
                       "샘플 없는 프리다이브에 스쿠버 V 합성을 그리면 없던 다이빙이 된다")
        let sta = freediveLog(tag: "STA", maxDepth: 0,
                              subs: [FreediveSubDive(index: 1, maxDepth: 0, duration: 240, surfaceIntervalBefore: 0)])
        XCTAssertEqual(ShareCardProfileSource.resolve(sta), .none)
        // DYN은 Ultra가 풀 바닥 수심을 샘플로 잡는다 — 그래도 종목 값이 아니다.
        let dyn = freediveLog(tag: "DYN", maxDepth: 1.8,
                              subs: [cwtDive(index: 1, maxDepth: 1.8, samples: Array(repeating: 1.8, count: 60))])
        XCTAssertEqual(ShareCardProfileSource.resolve(dyn), .none)
    }

    func testF28_scubaSourceIsUnchanged() {
        guard case let .scuba(v, estimated) = ShareCardProfileSource.resolve(scubaLog(maxDepth: 20, avgDepth: 12, duration: 1800)) else {
            return XCTFail("샘플 없는 스쿠버는 종전처럼 V 합성(추정)")
        }
        XCTAssertTrue(estimated)
        XCTAssertEqual(v.map(\.depth), [0, 10, 20, 12, 12, 12, 12, 8, 5, 5, 0])

        var measured = scubaLog()
        measured.routeSamples = routeSamples(count: 60)
        guard case let .scuba(_, measuredEstimated) = ShareCardProfileSource.resolve(measured) else {
            return XCTFail("routeSamples 스쿠버는 실측 곡선")
        }
        XCTAssertFalse(measuredEstimated)
        XCTAssertEqual(ShareCardProfileSource.resolve(scubaLog(duration: 30)), .none, "짧은 로그는 차트 영역을 접는다")
    }

    func testF28_freedivePointsSitOnSampleSeconds() {
        let points = ShareCardDepthProfile.freedivePoints(depthSamples: [0, 5, 10, 5, 0], span: 4)
        XCTAssertEqual(points.map(\.x), [0, 0.25, 0.5, 0.75, 1])
        XCTAssertEqual(points.map(\.depth), [0, 5, 10, 5, 0])
    }

    func testF28_cardCollapsesTheChartBandWhenThereIsNothingToDraw() throws {
        let src = compact(try source("DiveComputer/DiveLogShareCard.swift"))
        XCTAssertTrue(src.contains("let profile = ShareCardProfileSource.resolve(log)"))
        XCTAssertTrue(src.contains("let chartH: CGFloat = profileVisible ? sideLength * 0.34 : 0"),
                      "그릴 것이 없어도 차트 높이를 예약한다 — 포스터 한가운데가 빈 띠가 된다")
        XCTAssertTrue(src.contains("if profileVisible { depthProfile(profile) .frame(height: chartH) }"))
    }

    // MARK: - F29 히어로 값

    func testF29_dynamicHeroIsTheLongestMeasuredDistanceInThePoolUnit() {
        let yards = FreediveSubDive(index: 1, maxDepth: 1.8, duration: 70, surfaceIntervalBefore: 0,
                                    distance: 3 * 22.86, lapCount: 3, poolLength: 22.86, poolIsYards: true)
        let shorter = FreediveSubDive(index: 2, maxDepth: 1.6, duration: 50, surfaceIntervalBefore: 120,
                                      distance: 2 * 22.86, lapCount: 2, poolLength: 22.86, poolIsYards: true)
        XCTAssertEqual(LogHeadline.resolve(freediveLog(tag: "DYN", maxDepth: 1.8, subs: [yards, shorter])),
                       .distance(value: 75, unitSymbol: "yd"),
                       "75 yd 다이내믹이 '최대 수심 1.8 m'로 섰다")
        let metres = FreediveSubDive(index: 1, maxDepth: 1.2, duration: 60, surfaceIntervalBefore: 0,
                                     distance: 50, lapCount: 2, poolLength: 25)
        XCTAssertEqual(LogHeadline.resolve(freediveLog(tag: "DNF", maxDepth: 1.2, subs: [metres])),
                       .distance(value: 50, unitSymbol: "m"))
    }

    func testF29_noDepthDisciplinesNeverHeadlineDepth() {
        let noLaps = FreediveSubDive(index: 1, maxDepth: 1.8, duration: 70, surfaceIntervalBefore: 0)
        XCTAssertEqual(LogHeadline.resolve(freediveLog(tag: "DYN", maxDepth: 1.8, subs: [noLaps, noLaps])), .diveCount(2),
                       "랩 미입력 DYN은 잠수 횟수 — 부수 수심을 대표값으로 세우지 않는다")
        let target = FreediveSubDive(index: 1, maxDepth: 1.8, duration: 70, surfaceIntervalBefore: 0, distance: 100)
        XCTAssertEqual(LogHeadline.resolve(freediveLog(tag: "DYN", maxDepth: 1.8, subs: [target])), .diveCount(1),
                       "구버전 '목표 거리'(lapCount 없음)는 실측이 아니다")
        let holds = [FreediveSubDive(index: 1, maxDepth: 0, duration: 185, surfaceIntervalBefore: 0),
                     FreediveSubDive(index: 2, maxDepth: 0, duration: 242, surfaceIntervalBefore: 300)]
        XCTAssertEqual(LogHeadline.resolve(freediveLog(tag: "STA", maxDepth: 0, subs: holds)), .longestHold(seconds: 242))
        XCTAssertEqual(LogHeadline.resolve(freediveLog(tag: "STA", maxDepth: 0, subs: [])), .diveCount(0))
    }

    func testF29_depthDisciplinesAndScubaKeepMaxDepth() {
        let cwt = FreediveSubDive(index: 1, maxDepth: 32.4, duration: 120, surfaceIntervalBefore: 0)
        XCTAssertEqual(LogHeadline.resolve(freediveLog(tag: "CWT", maxDepth: 32.4, subs: [cwt])), .maxDepth(meters: 32.4))
        XCTAssertEqual(LogHeadline.resolve(freediveLog(tag: "FIM", maxDepth: 0, subs: [cwt])), .diveCount(1),
                       "수심 종목인데 수심이 없으면(센서 실패) 종전처럼 잠수 횟수")
        XCTAssertEqual(LogHeadline.resolve(freediveLog(tag: nil, maxDepth: 12, subs: [cwt])), .maxDepth(meters: 12),
                       "태그 없는 구 로그는 수심 유무로 — 워치 freediveUsesDepth와 같다")
        XCTAssertEqual(LogHeadline.resolve(scubaLog(maxDepth: 18)), .maxDepth(meters: 18))
        XCTAssertEqual(LogHeadline.resolve(scubaLog(maxDepth: 0.02)), .none)
    }

    /// 워치 DiveLogRecord.freediveUsesDepth와 같은 표.
    func testF29_usesDepthMatchesTheWatchRule() {
        let cases: [(String?, Double, Bool)] = [
            ("STA", 5, false), ("DYN", 1.8, false), ("DNF", 1.8, false),
            ("CWT", 0, true), ("CWTB", 30, true), ("FIM", 10, true),
            (nil, 0.04, false), (nil, 0.06, true), ("", 3, true),
        ]
        for (tag, depth, expected) in cases {
            XCTAssertEqual(LogHeadline.usesDepth(freediveLog(tag: tag, maxDepth: depth, subs: [])), expected,
                           "tag \(tag ?? "nil") depth \(depth)")
        }
        XCTAssertTrue(LogHeadline.usesDepth(scubaLog(maxDepth: 0)), "스쿠버는 항상 수심 로그다")
    }

    func testF29_detailHeaderAndShareCardShareTheRule() throws {
        let detail = compact(try source("DiveComputer/DiveLogDetailView.swift"))
        let header = try slice(detail, from: "private var headerCard: some View {", to: "private var freediveSubDives: [FreediveSubDive] {")
        XCTAssertTrue(header.contains("switch LogHeadline.resolve(log) {"))
        XCTAssertFalse(header.contains("if log.maxDepth > 0.05 {"), "헤더가 다시 수심만 본다")
        XCTAssertTrue(header.contains("StatItem(title: \"log.time\".localized, value: formatSessionDuration(log.duration))"))
        let card = compact(try source("DiveComputer/DiveLogShareCard.swift"))
        let cells = try slice(card, from: "private func buildMainStatCells() -> [MainStat] {", to: "private var statDivider: some View {")
        XCTAssertTrue(cells.contains("let headline = LogHeadline.resolve(log)"))
        XCTAssertFalse(cells.contains("if log.maxDepth > 0.05 {"), "공유 카드 히어로가 다시 수심만 본다")
    }

    // MARK: - F30 STA 표

    func testF30_staticTableCarriesTheHoldInItsMainColumn() {
        let sta = [FreediveSubDive(index: 1, maxDepth: 0, duration: 185, surfaceIntervalBefore: 0)]
        let key = FreediveSessionTable.headerKey(subs: sta, tag: "STA")
        XCTAssertEqual(key, "freedive.col.hold")
        XCTAssertTrue(FreediveSessionTable.mainColumnCarriesHold(headerKey: key))
        XCTAssertFalse(FreediveSessionTable.showsTimeColumn(headerKey: key), "정지 시간이 두 열에 두 번 찍힌다")

        // 다른 종목의 헤더 규칙은 그대로다(DiveLogDetailView에서 옮긴 판정).
        let depth = [FreediveSubDive(index: 1, maxDepth: 20, duration: 90, surfaceIntervalBefore: 0)]
        XCTAssertEqual(FreediveSessionTable.headerKey(subs: depth, tag: "CWT"), "freedive.col.depth")
        let laps = [FreediveSubDive(index: 1, maxDepth: 1.5, duration: 60, surfaceIntervalBefore: 0,
                                    distance: 50, lapCount: 2, poolLength: 25)]
        XCTAssertEqual(FreediveSessionTable.headerKey(subs: laps, tag: "DYN"), "freedive.col.distance")
        let target = [FreediveSubDive(index: 1, maxDepth: 0, duration: 60, surfaceIntervalBefore: 0, distance: 100)]
        XCTAssertEqual(FreediveSessionTable.headerKey(subs: target, tag: ""), "freedive.col.target")
        let noLapDyn = [FreediveSubDive(index: 1, maxDepth: 1.5, duration: 60, surfaceIntervalBefore: 0)]
        XCTAssertEqual(FreediveSessionTable.headerKey(subs: noLapDyn, tag: "DNF"), "freedive.col.distance")
        for k in ["freedive.col.depth", "freedive.col.distance", "freedive.col.target"] {
            XCTAssertTrue(FreediveSessionTable.showsTimeColumn(headerKey: k))
            XCTAssertFalse(FreediveSessionTable.mainColumnCarriesHold(headerKey: k))
        }
    }

    func testF30_tableIsWiredToTheColumnRule() throws {
        let src = compact(try source("DiveComputer/DiveLogDetailView.swift"))
        XCTAssertEqual(src.components(separatedBy: "if freediveShowsTimeColumn {").count - 1, 2,
                       "헤더와 데이터 행이 같은 게이트로 '시간' 열을 숨겨야 정렬이 맞는다")
        let main = try slice(src, from: "private func freediveColMain(_ sub: FreediveSubDive) -> String {",
                             to: "private func freediveProfileHero")
        XCTAssertTrue(main.contains("if FreediveSessionTable.mainColumnCarriesHold(headerKey: freediveColumnHeaderKey) { return formatDuration(sub.duration) }"))
    }

    // MARK: - F31 log.time = 지속 시간

    func testF31_logTimeMeansDurationInEveryLocale() throws {
        let expected = ["es": "Duración", "fr": "Durée", "it": "Durata", "ja": "時間", "pt-BR": "Duração"]
        let clockWords: Set<String> = ["Hora", "Heure", "Ora", "時刻"]
        for loc in Self.locales {
            let value = try XCTUnwrap(try strings(loc)["log.time"], "\(loc): log.time 없음")
            XCTAssertFalse(clockWords.contains(value), "\(loc): log.time이 '시각'이다 — 다이브 길이 위에 찍힌다: \(value)")
            if let want = expected[loc] { XCTAssertEqual(value, want, loc) }
        }
    }

    /// 키를 다시 번역한 근거: 모든 사용처가 **지속 시간**이다(시각을 뜻하는 사용처가 생기면 별도 키가 필요하다).
    func testF31_everyUseOfLogTimeLabelsADuration() throws {
        let dir = repoRoot().appendingPathComponent("DiveComputer")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        var sites = 0
        for file in files {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            for (i, line) in lines.enumerated() where line.contains("\"log.time\"") {
                sites += 1
                let context = line + (i + 1 < lines.count ? lines[i + 1] : "")
                let isDuration = context.contains("uration(log.duration)") || context.contains(".value(\"log.time\"")
                XCTAssertTrue(isDuration, "\(file.lastPathComponent):\(i + 1) — log.time이 지속 시간이 아닌 곳에 쓰였다: \(line)")
            }
        }
        XCTAssertGreaterThan(sites, 0)
    }

    // MARK: - F33 공유 카드 잘림

    func testF33_temperatureHedgeIsAFullWidthFootnoteNotACellSuffix() throws {
        let card = compact(try source("DiveComputer/DiveLogShareCard.swift"))
        XCTAssertFalse(card.contains("label: \"log.water_temp\".localized + \" · \" + \"provenance.temp_source_note\".localized"),
                       "출처 헤지가 다시 수온 칸 라벨에 붙었다 — 240px 칸에서 헤지 문구가 잘린다")
        XCTAssertTrue(card.contains("label: \"log.water_temp\".localized, value: tempValue,"))
        XCTAssertTrue(card.contains("Text(ShareCardText.uppercased(ShareCardContent.temperatureFootnote))"))
        XCTAssertEqual(ShareCardContent.temperatureFootnote,
                       "log.water_temp".localized + " · " + "provenance.temp_source_note".localized)
    }

    /// 칸 라벨·각주를 카드와 같은 글꼴(SF Rounded Bold 0.011 × 짧은 변, 자간 0.0014 × 짧은 변)로 실측한다.
    ///   축소(minimumScaleFactor) 없이 전체 크기에서 들어가야 한다.
    func testF33_mainRowLabelsAndFootnoteFitWithoutShrinkingInAllLocales() throws {
        var failures: [String] = []
        for loc in Self.locales {
            let s = try strings(loc)
            let locale = Locale(identifier: loc)
            func measure(_ key: String) -> CGFloat {
                width(ShareCardText.uppercased(s[key] ?? key, locale: locale), mainLabelFont, kern: mainLabelKern)
            }
            // 스쿠버 기본 4칸(시간·최대·평균·수온)
            for key in ["log.time", "log.max_depth", "log.avg_depth", "log.water_temp"] where measure(key) > mainCellWidth(4) {
                failures.append("\(loc)/\(key) \(measure(key)) > \(mainCellWidth(4))")
            }
            // 프리다이브 최대 3칸(시간·대표값·수온)
            for key in ["freedive.stat.longest_distance", "freedive.stat.longest_static", "freedive.stat.dives"]
                where measure(key) > mainCellWidth(3) {
                failures.append("\(loc)/\(key) \(measure(key)) > \(mainCellWidth(3))")
            }
            let foot = ShareCardText.uppercased((s["log.water_temp"] ?? "") + " · " + (s["provenance.temp_source_note"] ?? ""),
                                                locale: locale)
            let footW = width(foot, mainLabelFont, kern: mainLabelKern)
            if footW > cardContentWidth { failures.append("\(loc)/footnote \(footW) > \(cardContentWidth)") }
        }
        XCTAssertTrue(failures.isEmpty, "공유 카드 글자가 칸을 넘는다: \(failures)")
    }

    /// 부가 정보 칸 — 행 높이가 최대(0.14 × 짧은 변)일 때 글자 대비 폭이 가장 좁다. 라벨 축소 하한 0.7, 값 0.6.
    ///   HStack 간격은 Spacer 양쪽에도 붙는다(아이콘→VStack, VStack→Spacer).
    func testF33_pressureRowFitsWithinTheScaleFloorInAllLocales() throws {
        let rowH = side * 0.14
        let textWidth = (cardContentWidth - side * 0.02) / 2 - rowH * (0.12 * 2 + 0.75 + 0.18 + 0.18)
        let labelFont = rounded(rowH * 0.18, .bold)
        let valueFont = rounded(rowH * 0.32, .semibold)
        var failures: [String] = []
        for loc in Self.locales {
            let s = try strings(loc)
            for key in ["share.pressure", "share.pressure_est", "share.sac"] {
                let text = ShareCardText.uppercased(s[key] ?? key, locale: Locale(identifier: loc))
                let w = width(text, labelFont, kern: rowH * 0.18 * 0.10)
                if w * 0.7 > textWidth { failures.append("\(loc)/\(key) \(w)×0.7 > \(textWidth)") }
            }
        }
        for value in ["300 → 100 bar", "232 → 0 bar", "\(UnitConversion.decimal(28.4)) L/min"] {
            let w = width(value, valueFont)
            if w * 0.6 > textWidth { failures.append("value '\(value)' \(w)×0.6 > \(textWidth)") }
        }
        XCTAssertTrue(failures.isEmpty, "부가 정보 칸이 축소 하한에서도 넘친다(= 잘린다): \(failures)")

        // 위 산식이 카드의 실제 상수와 같은지(바뀌면 이 측정을 다시 해야 한다).
        let card = compact(try source("DiveComputer/DiveLogShareCard.swift"))
        for constant in ["let rowH = max(sideLength * 0.07, min(sideLength * 0.14, rawRowH))",
                         "let valueFont = rowH * 0.32", "let labelFont = rowH * 0.18",
                         "HStack(spacing: rowH * 0.18)", ".frame(width: rowH * 0.75, alignment: .center)",
                         ".tracking(labelFont * 0.10)", ".padding(.horizontal, rowH * 0.12)",
                         ".font(.system(size: sideLength * 0.011, weight: .bold, design: .rounded)) .tracking(sideLength * 0.0014)",
                         ".padding(sideLength * 0.055)", "HStack(spacing: sideLength * 0.020)"] {
            XCTAssertTrue(card.contains(constant), "카드 레이아웃 상수가 바뀌었다 — 폭 측정을 갱신하라: \(constant)")
        }
    }

    // MARK: - F34 압력 헤지

    func testF34_diverEnteredPressureIsNotAnEstimate() {
        var log = scubaLog(startBar: 200, endBar: 50)
        XCTAssertEqual(ShareCardContent.pressureLabelKey(for: log), "share.pressure_est")
        log.pressureUserEntered = true
        XCTAssertEqual(ShareCardContent.pressureLabelKey(for: log), "share.pressure",
                       "다이버가 SPG에서 읽어 적은 값에 '추정'을 붙인다 — 상세 화면과 모순")
        // 다이버가 적은 0 bar는 판독값이다(DiveLogGasDisplay와 같은 경계). 앱의 '모름'(0)은 그리지 않는다.
        log.endBar = 0
        XCTAssertTrue(ShareCardContent.canRender(.pressure, for: log))
        log.pressureUserEntered = nil
        XCTAssertFalse(ShareCardContent.canRender(.pressure, for: log))
    }

    func testF34_hedgeLivesInTheLabelOnce() throws {
        let card = compact(try source("DiveComputer/DiveLogShareCard.swift"))
        let extras = try slice(card, from: "private var extraItems: [ExtraItem] {", to: "private func extraCell(")
        XCTAssertFalse(extras.contains("estSuffix"), "값 뒤 '· 추정' 접미사가 돌아왔다 — SAC 헤지가 두 번 찍히고 긴 로케일에서 값이 잘린다")
        XCTAssertFalse(extras.contains("provenance.estimated_tag"))
        XCTAssertTrue(extras.contains("label: ShareCardContent.pressureLabelKey(for: log).localized"))
        for loc in Self.locales {
            let s = try strings(loc)
            let plain = try XCTUnwrap(s["share.pressure"], loc)
            let est = try XCTUnwrap(s["share.pressure_est"], "\(loc): share.pressure_est 없음")
            XCTAssertNotEqual(plain, est, loc)
            XCTAssertTrue(est.hasPrefix(plain), "\(loc): 추정 라벨이 압력 라벨에 헤지를 붙인 형태가 아니다: \(est)")
            XCTAssertFalse(est.contains("%"), loc)
        }
    }

    // MARK: - F35 미리보기 토글

    func testF35_freediveSheetOffersOnlyTogglesTheCardCanDraw() {
        let log = freediveLog(tag: "CWT", maxDepth: 30,
                              subs: [FreediveSubDive(index: 1, maxDepth: 30, duration: 120, surfaceIntervalBefore: 0)])
        let offered = Set(ShareCardContent.toggleGroups(for: log).flatMap { $0 })
        XCTAssertEqual(offered, [.mode, .date, .duration, .diveNumber],
                       "프리다이브에서 평균 수심·가스·SAC·압력·알고리즘·비행금지·(빈) 위치 토글은 아무것도 바꾸지 않는다")
    }

    func testF35_scubaTogglesFollowTheData() {
        var full = scubaLog()
        full.location = "Jeju"
        full.noFlyUntil = full.date.addingTimeInterval(14 * 3600)
        XCTAssertEqual(ShareCardContent.toggleGroups(for: full),
                       [[.mode, .date, .location], [.duration, .avgDepth],
                        [.gas, .sac, .pressure, .algorithm, .diveNumber, .noFly]])

        let recovered = scubaLog(avgDepth: 0, avgSAC: 0, endBar: 0)   // 크래시 복구 로그 — 추정 근거 없음
        let offered = Set(ShareCardContent.toggleGroups(for: recovered).flatMap { $0 })
        for dead in [ShareCardToggle.location, .avgDepth, .sac, .pressure, .noFly] {
            XCTAssertFalse(offered.contains(dead), "\(dead): 데이터가 없는데 토글이 남았다")
        }
        XCTAssertTrue(offered.isSuperset(of: [.mode, .date, .duration, .gas, .algorithm, .diveNumber]))
    }

    func testF35_alwaysShownFollowsTheSameRules() {
        var scuba = scubaLog()
        scuba.routeSamples = routeSamples(count: 60)
        XCTAssertEqual(ShareCardContent.alwaysShownKeys(for: scuba), ["log.dive_profile", "log.max_depth", "log.water_temp"])

        let sta = freediveLog(tag: "STA", maxDepth: 0,
                              subs: [FreediveSubDive(index: 1, maxDepth: 0, duration: 200, surfaceIntervalBefore: 0)])
        XCTAssertEqual(ShareCardContent.alwaysShownKeys(for: sta),
                       ["freedive.stat.longest_static", "log.water_temp", "share.freedive_discipline"],
                       "STA에는 그래프도 최대 수심도 없다 — '항상 표시' 문구가 거짓이었다")

        let cwt = freediveLog(tag: "CWT", maxDepth: 20,
                              subs: [cwtDive(index: 1, maxDepth: 20, samples: (0...80).map { Double(min($0, 80 - $0)) / 2 })])
        XCTAssertEqual(ShareCardContent.alwaysShownKeys(for: cwt),
                       ["freedive.profile.title", "log.max_depth", "log.water_temp", "share.freedive_discipline"])

        let text = ShareCardContent.alwaysShownText(for: sta, locale: Locale(identifier: "en"))
        for key in ShareCardContent.alwaysShownKeys(for: sta) {
            XCTAssertTrue(text.contains(key.localized), "문구에 '\(key.localized)'가 없다: \(text)")
        }
    }

    func testF35_sheetAndCardAreWiredToTheSameRules() throws {
        let sheet = compact(try source("DiveComputer/DiveLogSharePreviewSheet.swift"))
        XCTAssertTrue(sheet.contains("ShareCardContent.toggleGroups(for: log)"))
        XCTAssertTrue(sheet.contains("Text(ShareCardContent.alwaysShownText(for: log))"))
        XCTAssertFalse(sheet.contains("\"share.preview.always_shown\".localized"), "고정 문구가 돌아왔다")
        let card = compact(try source("DiveComputer/DiveLogShareCard.swift"))
        for toggle in ["avgDepth", "gas", "sac", "pressure", "algorithm", "noFly"] {
            XCTAssertTrue(card.contains("ShareCardContent.canRender(.\(toggle), for: log)"),
                          "카드의 \(toggle) 조건이 시트와 다른 판정을 쓴다")
        }
        for loc in Self.locales {
            let value = try XCTUnwrap(try strings(loc)["share.preview.always_shown_fmt"], "\(loc): 키 없음")
            XCTAssertEqual(value.components(separatedBy: "%@").count - 1, 1, loc)
            XCTAssertEqual(value.filter { $0 == "%" }.count, 1, loc)
        }
    }

    // MARK: - F36 경로 인사이트 라벨

    /// 375pt 폭(가장 좁은 iPhone)에서 라벨 폭 ≈ (375 − 32 − 8)/2 − 28 − 아이콘(≈13)·간격(4) ≈ 122pt. 줄바꿈을 허용하므로
    ///   남는 조건은 **한 낱말이 한 줄보다 길지 않을 것**(넘으면 낱말 중간에서 끊긴다).
    func testF36_routeLabelsWrapAtWordBoundaries() throws {
        let font = UIFont.systemFont(ofSize: 12, weight: .medium)   // microLabel = .caption medium, 기본 크기
        var failures: [String] = []
        for loc in Self.locales {
            let s = try strings(loc)
            for key in ["route.metric.avg_speed", "route.metric.activity", "route.metric.pattern",
                        "route.metric.drift", "route.metric.path_length"] {
                for word in (s[key] ?? key).split(separator: " ") where width(String(word), font) > 120 {
                    failures.append("\(loc)/\(key) '\(word)'")
                }
            }
        }
        XCTAssertTrue(failures.isEmpty, "한 줄보다 긴 낱말: \(failures)")
    }

    func testF36_routeLabelIsNoLongerSingleLine() throws {
        let src = compact(try source("DiveComputer/DiveLogDetailView.swift"))
        let card = try slice(src, from: "struct RouteInsightCard: View {", to: "#Preview(")
        let label = try slice(card, from: "Text(label)", to: "Spacer(minLength: 0)")
        XCTAssertFalse(label.contains(".lineLimit(1)"), "라벨이 다시 한 줄 고정이다 — pt-BR/it/fr/es/tr에서 잘린다")
        XCTAssertTrue(label.contains(".fixedSize(horizontal: false, vertical: true)"))
        XCTAssertTrue(card.contains(".frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading) .premiumCard(.compact)"))
        let grid = try slice(src, from: "struct RouteInsightsGrid: View {", to: "private func speedClass")
        XCTAssertTrue(grid.contains("Grid(horizontalSpacing: DiveSpacing.sm, verticalSpacing: DiveSpacing.sm)"),
                      "LazyVGrid는 셀을 행 높이로 늘리지 않는다 — 두 줄 라벨 옆 카드 높이가 어긋난다")
        XCTAssertEqual(grid.components(separatedBy: "GridRow {").count - 1, 2)
    }

    // MARK: - F38 대문자화

    func testF38_uppercasingFollowsTheLocale() {
        let tr = Locale(identifier: "tr")
        XCTAssertEqual(ShareCardText.uppercased("Maks. Derinlik", locale: tr), "MAKS. DERİNLİK")
        XCTAssertEqual(ShareCardText.uppercased("Kaynak kaydedilmedi", locale: tr), "KAYNAK KAYDEDİLMEDİ")
        XCTAssertEqual(ShareCardText.uppercased("Algorithm", locale: Locale(identifier: "en")), "ALGORITHM")
    }

    func testF38_cardHasNoLocaleBlindUppercasingOrEnglishFallback() throws {
        let card = try source("DiveComputer/DiveLogShareCard.swift")
        let code = card.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
        XCTAssertFalse(code.contains { $0.contains(".uppercased()") }, "로케일 없는 uppercased()가 남았다 — 튀르키예어 İ가 I가 된다")
        XCTAssertFalse(card.contains("?? \"Scuba\""), "구 로그(모드 없음)에 영어 'Scuba'가 찍힌다")
        XCTAssertTrue(card.contains("log.diveMode?.localizedName ?? DiveMode.scuba.localizedName"))
    }

    // MARK: - F39 합성 리포트 요약

    func testF39_syntheticReportSummaryIsNeverShown() {
        XCTAssertNil(LogDetailAICardText.summaryLine(report(profile: nil)),
                     "합성 리포트의 생성 판정이 '표시하지 않습니다' 바로 아래 찍힌다")
        let measured = report(profile: [DepthProfilePoint(t: 0, depth: 5, temp: nil, hr: nil)])
        XCTAssertEqual(LogDetailAICardText.summaryLine(measured), measured.localizedSummary)
    }

    func testF39_cardUsesTheGuardedLine() throws {
        let src = compact(try source("DiveComputer/DiveLogDetailView.swift"))
        let card = try slice(src, from: "private func aiReportCard(_ report: DiveReport) -> some View {",
                             to: "private var detailsSection: some View {")
        XCTAssertFalse(card.contains("Text(report.localizedSummary)"), "AI 카드가 요약을 무조건 그린다")
        XCTAssertTrue(card.contains("if let summary = LogDetailAICardText.summaryLine(report) {"))
    }

    // MARK: - F105 흰 글자 채움 대비

    private func rgb(_ color: Color, dark: Bool) -> (CGFloat, CGFloat, CGFloat) {
        let ui = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b)
    }

    private func contrastWithWhite(_ c: (CGFloat, CGFloat, CGFloat)) -> CGFloat {
        func f(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let l = 0.2126 * f(c.0) + 0.7152 * f(c.1) + 0.0722 * f(c.2)
        return 1.05 / (l + 0.05)
    }

    func testF105_whiteTextFillsMeetAAInBothModes() {
        let fills: [(String, Color)] = [
            ("temperatureChip", DetailFillTokens.temperatureChip),
            ("entryTag", DetailFillTokens.entryTag),
            ("exitTag", DetailFillTokens.exitTag),
            ("modeBadge.scuba", DetailFillTokens.modeBadge(.scuba)),
            ("modeBadge.freedive", DetailFillTokens.modeBadge(.freedive)),
        ]
        var failures: [String] = []
        for (name, color) in fills {
            for dark in [false, true] {
                let ratio = contrastWithWhite(rgb(color, dark: dark))
                if ratio < 4.5 { failures.append(String(format: "%@ [%@] %.2f:1", name, dark ? "dark" : "light", Double(ratio))) }
            }
        }
        XCTAssertTrue(failures.isEmpty, "흰 글자 채움이 WCAG AA(4.5:1) 미달: \(failures)")
        // 종전 채움이 실제로 미달이었는지(테스트가 결함을 잡는 형태인지) — 다크 모드 적응형 토큰.
        XCTAssertLessThan(contrastWithWhite(rgb(DiveColors.temperature, dark: true)), 4.5)
        XCTAssertLessThan(contrastWithWhite(rgb(DiveMode.freedive.primaryColor, dark: true)), 4.5)
    }

    func testF105_detailFillsUseTheDeepTokens() throws {
        let src = compact(try source("DiveComputer/DiveLogDetailView.swift"))
        // 2026-09-28 의도적 갱신(Datum 색 정리): 모드 알약은 DatumStatusInk를 거친다 — 플래그 OFF 갈래가 종전 그대로
        //   딥 채움 토큰(DetailFillTokens.modeBadge) 위 흰 글자인지를 그 순수 함수의 소스로 확인한다(Datum은 중립 칩).
        // 2.2 on/final에서 의도적으로 바꾼 기대값: 넘기는 플래그 UIRenewal.phase8Datum → 색·배경 플래그 UIRenewal.datumSurfaces.
        XCTAssertTrue(src.contains(".foregroundColor(DatumStatusInk.modeChipForeground(datum: UIRenewal.datumSurfaces))"))
        XCTAssertTrue(src.contains(".background(DatumStatusInk.modeChipFill(mode, datum: UIRenewal.datumSurfaces))"))
        let ink = compact(try source("DiveComputer/Design/DatumStatusInk.swift"))
        XCTAssertTrue(ink.contains("datum ? Datum.Color.fillTrack : DetailFillTokens.modeBadge(mode)"),
                      "플래그 OFF 모드 알약이 딥 채움 토큰이 아니다")
        XCTAssertTrue(ink.contains("datum ? Datum.Color.textSecondary : .white"), "플래그 OFF 모드 알약 글자가 흰색이 아니다")
        XCTAssertFalse(src.contains(".foregroundColor(.white) .padding(.horizontal, DiveSpacing.sm) .padding(.vertical, DiveSpacing.xs) .background(modeColor)"),
                       "모드 배지가 다시 적응형 modeColor 위에 흰 글자다")
        let map = try slice(src, from: "struct DivePointMapView: View {", to: "struct DiveMapAnnotation")
        XCTAssertFalse(map.contains(".background(DiveColors.temperature)"))
        XCTAssertFalse(map.contains("statEmerald.opacity(0.85)"))
        XCTAssertFalse(map.contains("statRose.opacity(0.85)"))
        XCTAssertTrue(map.contains(".background(DetailFillTokens.temperatureChip)"))
        XCTAssertTrue(map.contains(".background(item.type == .entry ? DetailFillTokens.entryTag : DetailFillTokens.exitTag)"))
    }
}
