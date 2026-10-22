//
//  DatumProfileChart.swift
//  DiveComputer (iPhone)
//
//  Datum 디자인 개편(UIRenewal.datumProfileChart) — 로그 상세의 다이브 프로필 차트.
//
//  오너 결정 2026-09-27 §1.8: "수심 그래프와 수온을 같은 축에 억지로 겹치지 말 것. 기본 프로필은 수심 최우선.
//  수온은 같은 X축을 공유하는 작은 별도 차트 또는 선택 가능한 overlay. 수온 단위와 범위가 명확해야 함."
//
//  고른 형태: **같은 시간축을 공유하는 작은 별도 차트(아래 띠)** — 토글 overlay가 아니다.
//   · 이중 y축은 두 눈금의 비율이 임의라, 수심 선과 수온 선이 만나거나 평행해 보이는 것이 데이터가 아니라
//     눈금 선택의 결과다(종전 차트는 수온을 로그 요약 min/max로 수심 스케일에 매핑했다 — mapTempToDepthScale).
//     overlay를 '선택 가능'하게 해도 켜는 순간 같은 문제가 돌아온다.
//   · Apple 앱의 관례도 같다: 서로 다른 단위의 시계열은 시간축을 맞춘 차트를 위아래로 쌓는다(건강의 심박·
//     날씨의 시간별 차트·주식의 거래량 띠). 숨은 토글 상태가 없으니 사용자가 수온이 있는지 찾을 필요도 없다.
//   · 수온 띠는 자기 y축을 가진다: 실제로 그린 샘플의 최저·최고를 사용자 단위(°C/°F)로 눈금과 라벨에 적는다.
//   · 스크럽은 두 차트가 같은 선택 상태를 공유한다 — 한쪽을 문지르면 두 차트에 같은 시각의 룰이 서고,
//     판독 줄은 **같은 샘플**(같은 t)의 수심과 수온을 함께 보인다.
//   · 점은 각 샘플의 t(분)에 놓는다 — 인덱스가 아니다(RouteReplayTimeline 규칙). 워치가 3600개를 넘으면
//     솎아 간격이 고르지 않다(RouteTimeAxisTests의 픽스처).
//   · 수온 샘플이 없는 로그는 띠를 숨기고 짧은 안내를 둔다. 평평한 가짜 선을 그리지 않는다. 샘플 사이의
//     빈 구간도 잇지 않는다(측정처럼 보이는 직선이 된다).
//
//  계산 엔진·모델·저장 형식 비접촉 — 이미 있는 DepthProfilePoint(t·depth·temp)를 표시만 한다.
//  플래그가 꺼져 있으면 DiveLogDetailView는 종전 차트를 그대로 그린다(§1.10).
//

import SwiftUI
import Charts
import Accessibility

// MARK: - 표시 모델 (순수)

/// Datum 프로필 차트의 표시 결정. 뷰·엔진과 무관한 순수 함수라 테스트가 직접 부른다.
enum DatumProfileModel {

    /// 프로필 한 점의 표시값 — x는 **샘플 시각**(분), y는 사용자 단위. 저장 단위(m·°C) 값도 같이 든다 —
    ///   VoiceOver 차트 설명이 제품 포맷터(formatDepth/formatTemp)를 한 번만 부르게(표시 단위를 되돌려 변환하지 않는다).
    struct PlotPoint: Identifiable, Equatable {
        let id: Int
        let t: Int
        let minutes: Double
        let depthDisplay: Double
        let temperatureDisplay: Double?
        let depthMeters: Double
        let temperatureCelsius: Double?
    }

    /// 수온 띠의 연속 구간 — 수온이 없는 샘플에서 끊는다.
    struct TemperatureRun: Identifiable, Equatable {
        let id: Int
        let points: [PlotPoint]
    }

    /// 수온 띠 눈금 — 실제로 그린 샘플의 범위(사용자 단위).
    struct TemperatureScale: Equatable {
        let minDisplay: Double
        let maxDisplay: Double
        let domain: ClosedRange<Double>
        /// 눈금을 둘 값 — 최저·최고. 둘이 같은 라벨이 되는 평평한 기록은 하나.
        let tickValues: [Double]
        let tickLabels: [String]
    }

    enum TemperatureStrip: Equatable {
        /// 수온 샘플이 하나 이상 — 띠를 그린다.
        case chart(TemperatureScale)
        /// 수온 샘플이 없다 — 띠를 숨기고 안내를 둔다(가짜 선 금지).
        case noSamples
    }

    /// 스크럽 판독 — 같은 샘플의 수심·수온.
    struct Readout: Equatable {
        let t: Int
        let minutes: Double
        let timeText: String
        let depthText: String
        /// 그 샘플에 수온이 없으면 nil(띠의 빈 구간) — 이웃 샘플 값으로 채우지 않는다.
        let temperatureText: String?
        let depthDisplay: Double
        let temperatureDisplay: Double?
    }

    // MARK: 점

    /// 시각 순으로 정렬한 표시 점. 같은 t가 두 번 오면 먼저 온 것을 쓴다(스크럽이 한 시각에 한 값만 가리키게).
    static func plotPoints(profile: [DepthProfilePoint],
                           depthUnit: DepthUnit,
                           temperatureUnit: TemperatureUnit) -> [PlotPoint] {
        let ordered = profile.enumerated().sorted { a, b in
            a.element.t != b.element.t ? a.element.t < b.element.t : a.offset < b.offset
        }
        var out: [PlotPoint] = []
        out.reserveCapacity(ordered.count)
        var lastT: Int?
        for (_, p) in ordered {
            if p.t == lastT { continue }
            lastT = p.t
            out.append(PlotPoint(id: out.count,
                                 t: p.t,
                                 minutes: Double(p.t) / 60.0,
                                 depthDisplay: UnitConversion.depthValue(max(0, p.depth), unit: depthUnit),
                                 temperatureDisplay: p.temp.map { temperatureValue($0, unit: temperatureUnit) },
                                 depthMeters: max(0, p.depth),
                                 temperatureCelsius: p.temp))
        }
        return out
    }

    static func temperatureValue(_ celsius: Double, unit: TemperatureUnit) -> Double {
        unit == .fahrenheit ? UnitConversion.celsiusToFahrenheit(celsius) : celsius
    }

    /// 두 차트가 공유하는 x 도메인(분) — 0부터 마지막 샘플과 로그 시간 중 늦은 쪽까지.
    ///   곡선도, 다이브 시간도 잘리지 않는다. 마지막 샘플이 로그 시간보다 이르면 그만큼 빈칸이 정직하게 남는다.
    static func xDomainMinutes(points: [PlotPoint], duration: TimeInterval) -> ClosedRange<Double> {
        let lastT = Double(points.last?.t ?? 0)
        let end = max(lastT, duration.isFinite ? duration : 0) / 60.0
        return 0...max(end, 1.0 / 60.0)
    }

    /// 수심 y 도메인(사용자 단위, 음수 = 아래) — 요약 maxDepth와 샘플 최대 중 큰 값의 1.2배(종전 차트와 같은 여유).
    static func depthDomain(points: [PlotPoint], logMaxDepthMeters: Double, depthUnit: DepthUnit) -> ClosedRange<Double> {
        let sampleMax = points.map(\.depthDisplay).max() ?? 0
        let logMax = UnitConversion.depthValue(max(0, logMaxDepthMeters), unit: depthUnit)
        let floor = max(1.0, max(sampleMax, logMax) * 1.2)
        return -floor...0
    }

    // MARK: 수온 띠

    /// 수온 연속 구간 — 수온이 없는 샘플에서 끊는다. 빈 구간을 잇는 직선은 측정처럼 보인다.
    static func temperatureRuns(_ points: [PlotPoint]) -> [TemperatureRun] {
        var runs: [TemperatureRun] = []
        var current: [PlotPoint] = []
        for p in points {
            if p.temperatureDisplay != nil {
                current.append(p)
            } else if !current.isEmpty {
                runs.append(TemperatureRun(id: runs.count, points: current))
                current = []
            }
        }
        if !current.isEmpty { runs.append(TemperatureRun(id: runs.count, points: current)) }
        return runs
    }

    /// 띠를 그릴지와 그 눈금. 게이트는 종전 차트와 같은 `LogProfileSource.hasPlottableTemperature`
    ///   (로그 요약에 수온이 없으면 샘플 수온도 믿지 않는다). 범위는 로그 요약이 아니라 **그린 샘플**에서 나온다 —
    ///   눈금 라벨이 선과 다른 범위를 말하지 않게.
    static func temperatureStrip(profile: [DepthProfilePoint],
                                 logHasTemperature: Bool,
                                 temperatureUnit: TemperatureUnit) -> TemperatureStrip {
        guard LogProfileSource.hasPlottableTemperature(profile: profile, logHasTemperature: logHasTemperature) else {
            return .noSamples
        }
        let celsius = profile.compactMap(\.temp).filter(\.isFinite)
        guard let minC = celsius.min(), let maxC = celsius.max() else { return .noSamples }
        let minD = temperatureValue(minC, unit: temperatureUnit)
        let maxD = temperatureValue(maxC, unit: temperatureUnit)

        // 라벨은 제품의 온도 규칙(UnitConversion.formatTemp)을 쓴다. 정수로 반올림해 두 라벨이 같아지면
        //   한 자리 소수로 — 서로 다른 최저·최고가 같은 글자로 찍히지 않게. 그래도 같으면 평평한 기록: 라벨 하나.
        var digits = 0
        var lo = UnitConversion.formatTemp(minC, unit: temperatureUnit, fractionDigits: digits)
        var hi = UnitConversion.formatTemp(maxC, unit: temperatureUnit, fractionDigits: digits)
        if lo == hi && minC != maxC {
            digits = 1
            lo = UnitConversion.formatTemp(minC, unit: temperatureUnit, fractionDigits: digits)
            hi = UnitConversion.formatTemp(maxC, unit: temperatureUnit, fractionDigits: digits)
        }
        let flat = lo == hi

        // 플롯 여유 — 선이 띠의 위아래 가장자리에 붙지 않게. 평평하면 사용자 단위 ±1.
        let span = maxD - minD
        let pad = flat ? 1.0 : max(span * 0.2, 0.3)
        let domain = (minD - pad)...(maxD + pad)
        return .chart(TemperatureScale(minDisplay: minD,
                                       maxDisplay: maxD,
                                       domain: domain,
                                       tickValues: flat ? [minD] : [minD, maxD],
                                       tickLabels: flat ? [lo] : [lo, hi]))
    }

    // MARK: 스크럽

    /// 선택한 x(분)에 **시각이 가장 가까운** 샘플 — 이분 탐색(인덱스 비례 추정 금지: 솎인 구간은 간격이 2초다).
    ///   같은 거리면 앞 샘플.
    static func nearestIndex(toMinutes x: Double, in points: [PlotPoint]) -> Int? {
        guard !points.isEmpty, x.isFinite else { return nil }
        let target = x * 60.0
        var lo = 0, hi = points.count - 1
        if target <= Double(points[lo].t) { return lo }
        if target >= Double(points[hi].t) { return hi }
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if Double(points[mid].t) <= target { lo = mid } else { hi = mid }
        }
        let dLo = target - Double(points[lo].t)
        let dHi = Double(points[hi].t) - target
        return dHi < dLo ? hi : lo
    }

    static func readout(atMinutes x: Double?,
                        points: [PlotPoint],
                        profile: [DepthProfilePoint],
                        depthUnit: DepthUnit,
                        temperatureUnit: TemperatureUnit) -> Readout? {
        guard let x, let i = nearestIndex(toMinutes: x, in: points) else { return nil }
        let p = points[i]
        // 원본 °C/m 값으로 제품 포맷터를 부른다(표시 단위 변환을 두 번 하지 않는다).
        let source = profile.first { $0.t == p.t }
        let depthMeters = max(0, source?.depth ?? 0)
        return Readout(t: p.t,
                       minutes: p.minutes,
                       timeText: elapsedText(seconds: p.t),
                       depthText: UnitConversion.formatDepth(depthMeters, unit: depthUnit),
                       temperatureText: source?.temp.map { UnitConversion.formatTemp($0, unit: temperatureUnit) },
                       depthDisplay: p.depthDisplay,
                       temperatureDisplay: p.temperatureDisplay)
    }

    // MARK: 시간축

    /// 시간축 눈금(분). 보통 크기는 0부터, 1·2·5·10·15·20·30·60·120·240분 중 눈금이 5개 이하가 되는 가장 작은 간격.
    ///   접근성 크기는 **처음과 끝 두 개**(0:00과 다이브 끝) — 큰 글자 라벨 셋은 플롯 폭에 들어가지 않아 겹치는 쪽이
    ///   숨었고(.greedy), 0:00은 가장자리에서 빠져 가운데 라벨 하나만 남았다(2026-09-27 리뷰, AX4 캡처). 두 라벨도 플롯
    ///   폭에 안 들어가면(`bothEndsFit == false`, AX5) **끝 하나** — .greedy는 앞의 0:00을 남기는데, 경과 시간 축의 0은
    ///   말하지 않아도 되고 다이브 길이를 말하는 것은 끝 라벨이다.
    static func timeTicks(domain: ClosedRange<Double>, accessibilitySize: Bool, bothEndsFit: Bool = true) -> [Double] {
        let lo = domain.lowerBound, hi = domain.upperBound
        guard lo.isFinite, hi.isFinite, hi > lo else { return [lo] }
        if accessibilitySize { return bothEndsFit ? [lo, hi] : [hi] }
        let span = hi - lo
        let steps: [Double] = [1, 2, 5, 10, 15, 20, 30, 60, 120, 240]
        let step = steps.first { (span / $0).rounded(.down) + 1 <= 5 } ?? (span / 4)
        var ticks: [Double] = []
        var k = 0.0
        while lo + k * step <= hi + 1e-9 {
            ticks.append(lo + k * step)
            k += 1
        }
        return ticks.count >= 2 ? ticks : [lo, hi]
    }

    /// 처음·끝 라벨이 플롯 폭 안에 겹치지 않고 들어가는지. 플롯 폭을 아직 모르면(첫 배치) 들어간다고 본다 —
    ///   그래도 겹치면 .greedy가 숨긴다(잘라 내지는 않는다).
    static func endLabelsFit(startLabelWidth: CGFloat, endLabelWidth: CGFloat, plotWidth: CGFloat,
                             gap: CGFloat = 8) -> Bool {
        plotWidth <= 0 || startLabelWidth + endLabelWidth + gap <= plotWidth
    }

    /// 시간축 라벨 폭 — 라벨과 같은 글꼴(caption2, 고정폭 숫자, 현재 글자 크기)을 런타임 UIFont로 잰다(em 근사 금지).
    static func timeLabelWidth(_ text: String, dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(dynamicTypeSize))
        let size = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: traits).pointSize
        let font = UIFont.monospacedDigitSystemFont(ofSize: size, weight: .regular)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// 시간축 라벨이 눈금의 어느 쪽으로 뻗는지. 도메인 시작의 라벨은 오른쪽으로, 끝의 라벨은 왼쪽으로 뻗어야 카드 안에
    ///   남는다 — 가운데 정렬이면 0:00은 y축 열 쪽으로, 끝 라벨은 카드 밖으로 반쯤 나가 Charts가 빼 버린다.
    enum TimeTickAnchor: Equatable { case leading, center, trailing }

    static func timeTickAnchor(minutes: Double, domain: ClosedRange<Double>) -> TimeTickAnchor {
        let eps = max((domain.upperBound - domain.lowerBound) * 0.02, 1e-9)
        if minutes <= domain.lowerBound + eps { return .leading }
        if minutes >= domain.upperBound - eps { return .trailing }
        return .center
    }

    // MARK: VoiceOver

    /// 스크럽 판독의 VoiceOver 문장 — 값마다 계열 이름을 붙인다(어느 계열인지 말하는 선 샘플은 VoiceOver에 없다).
    ///   그 샘플에 수온이 없으면(띠의 빈 구간) 대시 대신 "이 시각 기록 없음"으로 읽는다. 시각은 `log.time`이 아니라
    ///   전용 문구로 — `log.time`은 es/fr/it/pt-BR/tr에서 '소요 시간(Duración·Durée…)'이라 한 시점을 다이브 시간처럼 읽힌다.
    static func readoutAccessibilityText(_ r: Readout, showsTemperature: Bool) -> String {
        var parts = [String(format: "datum.profile.at_time_a11y".localized, r.timeText),
                     "\("field.depth".localized) \(r.depthText)"]
        if showsTemperature {
            parts.append("\("log.water_temp".localized) \(r.temperatureText ?? "datum.profile.temp_gap_a11y".localized)")
        }
        return parts.joined(separator: ", ")
    }

    /// 오디오 그래프 한 계열 — x는 샘플 시각(분), y는 저장 단위 값(m·°C). AXChartDescriptor로 옮기기 전의 순수 값이라
    ///   테스트가 직접 읽는다(AXDataPoint의 값은 Swift에서 ObjC 래퍼로만 보인다).
    struct AudioPoint: Equatable {
        let minutes: Double
        let value: Double
    }

    struct AudioSeries: Equatable {
        let name: String
        let isContinuous: Bool
        let points: [AudioPoint]
    }

    /// 수심 계열 — 그린 점과 같은 샘플, 같은 x(샘플 시각).
    static func depthAudioSeries(_ points: [PlotPoint]) -> AudioSeries {
        AudioSeries(name: "field.depth".localized, isContinuous: true,
                    points: points.map { AudioPoint(minutes: $0.minutes, value: $0.depthMeters) })
    }

    /// 수온 계열 — 수온이 있는 샘플만 점이 된다(빈 구간을 0이나 이웃 값으로 채우지 않는다). 빈 구간이 있으면 연속
    ///   계열이 아니다(오디오 그래프가 빈 구간을 잇지 않게).
    static func temperatureAudioSeries(_ points: [PlotPoint]) -> AudioSeries {
        let measured = points.compactMap { p -> AudioPoint? in
            guard let c = p.temperatureCelsius, c.isFinite else { return nil }
            return AudioPoint(minutes: p.minutes, value: c)
        }
        return AudioSeries(name: "log.water_temp".localized, isContinuous: temperatureRuns(points).count <= 1,
                           points: measured)
    }

    /// 수심 차트의 오디오 그래프·차트 세부 정보(VoiceOver). 값 읽기는 제품 포맷터(사용자 단위).
    static func depthChartDescriptor(points: [PlotPoint], xDomain: ClosedRange<Double>, depthUnit: DepthUnit,
                                     title: String, summary: String) -> AXChartDescriptor {
        let series = depthAudioSeries(points)
        let maxMeters = max(series.points.map(\.value).max() ?? 0, 1)
        return AXChartDescriptor(title: title, summary: summary,
                                 xAxis: timeAxisDescriptor(xDomain),
                                 yAxis: AXNumericDataAxisDescriptor(title: "field.depth".localized, range: 0...maxMeters,
                                                                    gridlinePositions: []) { meters in
                                     UnitConversion.formatDepth(meters, unit: depthUnit)
                                 },
                                 additionalAxes: [], series: [axSeries(series)])
    }

    /// 수온 띠의 오디오 그래프. 값 읽기는 제품 포맷터(사용자 단위).
    static func temperatureChartDescriptor(points: [PlotPoint], xDomain: ClosedRange<Double>,
                                           temperatureUnit: TemperatureUnit,
                                           title: String, summary: String) -> AXChartDescriptor {
        let series = temperatureAudioSeries(points)
        let values = series.points.map(\.value)
        let lo = values.min() ?? 0, hi = values.max() ?? 0
        return AXChartDescriptor(title: title, summary: summary,
                                 xAxis: timeAxisDescriptor(xDomain),
                                 yAxis: AXNumericDataAxisDescriptor(title: "log.water_temp".localized,
                                                                    range: lo < hi ? lo...hi : (lo - 1)...(hi + 1),
                                                                    gridlinePositions: []) { celsius in
                                     UnitConversion.formatTemp(celsius, unit: temperatureUnit)
                                 },
                                 additionalAxes: [], series: [axSeries(series)])
    }

    private static func axSeries(_ s: AudioSeries) -> AXDataSeriesDescriptor {
        AXDataSeriesDescriptor(name: s.name, isContinuous: s.isContinuous,
                               dataPoints: s.points.map { AXDataPoint(x: $0.minutes, y: $0.value) })
    }

    private static func timeAxisDescriptor(_ xDomain: ClosedRange<Double>) -> AXNumericDataAxisDescriptor {
        AXNumericDataAxisDescriptor(title: "datum.profile.elapsed_axis".localized, range: xDomain,
                                    gridlinePositions: []) { minutes in
            DatumProfileModel.elapsedText(seconds: Int((minutes * 60).rounded()))
        }
    }

    /// 경과 시각 "m:ss" / 한 시간 이상 "h:mm:ss" — 숫자만이라 로케일 문구가 필요 없다.
    static func elapsedText(seconds: Int) -> String {
        let s = max(0, seconds)
        if s >= 3600 {
            return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
        }
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - 잉크

/// Datum 제안서의 토큰 중 이 차트가 쓰는 셋 — accent(= series.depth), ink.temp, line.datum. 상태색(caution·critical)은
///   쓰지 않는다 — 이 차트에는 안전 판정이 없다.
///
/// **값은 공용 토큰 한 곳뿐이다.** 세 멤버는 datum/foundation의 `Datum.Color.*`(Assets.xcassets/Datum/*.colorset)를 가리키는
///   별칭이다. profile 레인이 따로 자라는 동안 여기에 옮겨 적었던 네 변형 값은 2.2 최종 통합에서 지웠다 — 값이 둘이면
///   액센트가 둘이 된다(§1.1 '액센트 하나'). DatumProfileChartTests P11이 네 변형(라이트 / 다크 / 고대비 / 다크+고대비)을
///   hex로 고정하고, 별칭으로 바꾼 뒤에도 같은 기대값으로 통과한다. DatumIntegrationContractTests가 이 파일에 hex·UIColor 값이
///   다시 생기지 않는지 소스로 고정한다.
enum DatumProfileInk {
    /// accent · Board Blue — series.depth.
    static let depth = Datum.Color.accent
    /// ink.temp — 수온을 선으로 그릴 때만.
    static let temperature = Datum.Color.inkTemp
    /// line.datum — 0 m 기준선 전용.
    static let datumLine = Datum.Color.datumLine
}

// MARK: - 뷰

/// 수심(주) + 수온 띠(보조)를 같은 시간축으로 쌓은 프로필 차트. 카드·섹션 제목은 호출하는 화면이 그린다.
struct DatumProfileChart: View {
    let profile: [DepthProfilePoint]
    let markers: [DiveMarker]
    let logMaxDepthMeters: Double
    let duration: TimeInterval
    let logHasTemperature: Bool
    let depthUnit: DepthUnit
    let temperatureUnit: TemperatureUnit
    /// VoiceOver 요약(종전 차트와 같은 문구) — 호출하는 화면이 만든다.
    let accessibilitySummary: String

    /// 두 차트가 공유하는 스크럽 선택(분). 한 상태를 두 차트에 묶어야 룰과 판독이 같은 시각을 가리킨다.
    @State private var selectedMinutes: Double?

    /// y축 라벨 열의 폭 — 두 차트가 같아야 플롯 영역의 x가 맞는다. 글자 크기를 따라 커진다.
    @ScaledMetric(relativeTo: .caption2) private var axisLabelWidth: CGFloat = 44
    /// 수심 차트 높이 — 종전 차트와 같은 200pt. 수온 띠는 보조라 64pt(시간축 라벨 몫은 글자 크기를 따른다).
    private let depthChartHeight: CGFloat = 200
    private let temperaturePlotHeight: CGFloat = 64
    @ScaledMetric(relativeTo: .caption2) private var timeAxisAllowance: CGFloat = 22
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// 차트 폭(두 차트가 같다) — 접근성 크기에서 처음·끝 시간 라벨이 둘 다 들어가는지 재는 데만 쓴다.
    @State private var chartWidth: CGFloat = 0
    /// y축 라벨 열과 플롯 사이 여유(Charts 기본 간격보다 넉넉히) — 플롯 폭 = 차트 폭 − 라벨 열 − 이 값.
    private let yAxisLabelGap: CGFloat = 12

    init(profile: [DepthProfilePoint], markers: [DiveMarker], logMaxDepthMeters: Double,
         duration: TimeInterval, logHasTemperature: Bool, depthUnit: DepthUnit,
         temperatureUnit: TemperatureUnit, accessibilitySummary: String) {
        self.profile = profile
        self.markers = markers
        self.logMaxDepthMeters = logMaxDepthMeters
        self.duration = duration
        self.logHasTemperature = logHasTemperature
        self.depthUnit = depthUnit
        self.temperatureUnit = temperatureUnit
        self.accessibilitySummary = accessibilitySummary
        #if DEBUG
        // 📸 캡처 전용(DEBUG): `-promoProfileScrubSeconds <초>` — 스크럽 판독 상태를 손가락 없이 찍는다.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-promoProfileScrubSeconds"), i + 1 < args.count, let s = Double(args[i + 1]) {
            _selectedMinutes = State(initialValue: s / 60.0)
        }
        #endif
    }

    private var points: [DatumProfileModel.PlotPoint] {
        DatumProfileModel.plotPoints(profile: profile, depthUnit: depthUnit, temperatureUnit: temperatureUnit)
    }

    var body: some View {
        let pts = points
        let strip = DatumProfileModel.temperatureStrip(profile: profile, logHasTemperature: logHasTemperature,
                                                       temperatureUnit: temperatureUnit)
        let xDomain = DatumProfileModel.xDomainMinutes(points: pts, duration: duration)
        let readout = DatumProfileModel.readout(atMinutes: selectedMinutes, points: pts, profile: profile,
                                                depthUnit: depthUnit, temperatureUnit: temperatureUnit)
        let hasStrip: Bool = { if case .chart = strip { return true } else { return false } }()

        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            headerRow(readout: readout, showsTemperature: hasStrip)

            depthChart(points: pts, xDomain: xDomain, readout: readout, showsXAxis: !hasStrip)
                .frame(height: depthChartHeight)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("a11y.depth_profile_chart".localized))
                .accessibilityValue(Text(accessibilitySummary))
                // 샘플별 값은 오디오 그래프·차트 세부 정보로 — 요약 두 줄만으로는 스크럽 판독에 닿을 수 없다.
                .accessibilityChartDescriptor(DatumChartAXDescriptor {
                    DatumProfileModel.depthChartDescriptor(points: pts, xDomain: xDomain, depthUnit: depthUnit,
                                                           title: "a11y.depth_profile_chart".localized,
                                                           summary: accessibilitySummary)
                })

            switch strip {
            case .chart(let scale):
                temperatureStripView(points: pts, scale: scale, xDomain: xDomain, readout: readout)
            case .noSamples:
                noTemperatureNote
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { chartWidth = $0 }
    }

    // MARK: 머리줄 — 범례 / 스크럽 판독

    /// 범례와 판독이 같은 자리를 번갈아 쓴다. 둘 다 배치해 두고 하나만 보이게 해 높이가 흔들리지 않는다.
    private func headerRow(readout: DatumProfileModel.Readout?, showsTemperature: Bool) -> some View {
        ZStack(alignment: .leading) {
            legend(ink: DatumProfileInk.depth,
                   text: String(format: "log.chart.depth".localized, depthUnit.symbol))
                .opacity(readout == nil ? 1 : 0)
                .accessibilityHidden(readout != nil)
            readoutRow(readout, showsTemperature: showsTemperature)
                .opacity(readout == nil ? 0 : 1)
                .accessibilityHidden(readout == nil)
        }
    }

    private func legend(ink: Color, text: String) -> some View {
        HStack(spacing: DiveSpacing.xs) {
            lineSample(ink)
            Text(text)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
        }
    }

    /// 범례는 색 점이 아니라 선 샘플 + 글자(제안서 '차트 공통').
    private func lineSample(_ ink: Color) -> some View {
        Capsule()
            .fill(ink)
            .frame(width: 14, height: 2.5)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func readoutRow(_ r: DatumProfileModel.Readout?, showsTemperature: Bool) -> some View {
        let time = r?.timeText ?? DatumProfileModel.elapsedText(seconds: 0)
        let depth = r?.depthText ?? UnitConversion.formatDepth(0, unit: depthUnit)
        // 그 샘플에 수온이 없으면(띠의 빈 구간) 대시 — 이웃 값으로 채우지 않는다.
        let temp = r?.temperatureText ?? "—"
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DiveSpacing.md) {
                readoutTime(time)
                readoutValue(DatumProfileInk.depth, depth)
                if showsTemperature { readoutValue(DatumProfileInk.temperature, temp) }
            }
            .fixedSize(horizontal: true, vertical: false)
            // 큰 글자에서 한 줄에 안 들어가면 세로로 쌓는다 — 잘라 내지 않는다.
            VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                readoutTime(time)
                readoutValue(DatumProfileInk.depth, depth)
                if showsTemperature { readoutValue(DatumProfileInk.temperature, temp) }
            }
        }
        // 값마다 계열 이름을 붙여 읽는다 — 선 샘플은 VoiceOver에 보이지 않아 '.combine'은 "23:00, 17.3 m, —"로 읽었다.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(r.map { DatumProfileModel.readoutAccessibilityText($0, showsTemperature: showsTemperature) } ?? ""))
    }

    private func readoutTime(_ text: String) -> some View {
        Text(text)
            .font(DiveTypography.Phone.caption.monospacedDigit())
            .foregroundColor(DiveColors.iphoneLabelSecondary)
    }

    /// 판독 값 — 값은 기본 글자색(상태색 아님), 어느 계열인지는 옆의 선 샘플이 말한다.
    private func readoutValue(_ ink: Color, _ text: String) -> some View {
        HStack(spacing: DiveSpacing.xs) {
            lineSample(ink)
            Text(text)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundColor(DiveColors.iphoneLabelPrimary)
        }
    }

    // MARK: 수심 차트 (주)

    private func depthChart(points: [DatumProfileModel.PlotPoint], xDomain: ClosedRange<Double>,
                            readout: DatumProfileModel.Readout?, showsXAxis: Bool) -> some View {
        let yDomain = DatumProfileModel.depthDomain(points: points, logMaxDepthMeters: logMaxDepthMeters,
                                                    depthUnit: depthUnit)
        let floor = yDomain.lowerBound
        return Chart {
            ForEach(points) { p in
                let y = max(floor, -p.depthDisplay)
                AreaMark(x: .value("log.time".localized, p.minutes),
                         yStart: .value("datum", 0.0),
                         yEnd: .value("field.depth".localized, y))
                    .foregroundStyle(DatumProfileInk.depth.opacity(0.14))
                LineMark(x: .value("log.time".localized, p.minutes),
                         y: .value("field.depth".localized, y))
                    .foregroundStyle(DatumProfileInk.depth)
                    .lineStyle(StrokeStyle(lineWidth: 2))
            }

            // 0 m 기준선(Datum) — 프로필은 이 선에 매달린다.
            RuleMark(y: .value("datum", 0.0))
                .foregroundStyle(DatumProfileInk.datumLine)
                .lineStyle(StrokeStyle(lineWidth: 1))

            // 액션 버튼 표시 지점 — 실제 관측된 시각·수심. 안전 판정이 아니므로 상태색(앰버)이 아니라 중립색.
            ForEach(markers) { mark in
                PointMark(x: .value("log.time".localized, mark.seconds / 60.0),
                          y: .value("field.depth".localized,
                                    max(floor, -UnitConversion.depthValue(max(0, mark.depth), unit: depthUnit))))
                    .symbol(.diamond)
                    .symbolSize(60)
                    .foregroundStyle(DiveColors.iphoneLabelPrimary)
            }

            if let r = readout {
                RuleMark(x: .value("log.time".localized, r.minutes))
                    .foregroundStyle(DiveColors.iphoneLabelSecondary)
                    .lineStyle(StrokeStyle(lineWidth: 1))
                PointMark(x: .value("log.time".localized, r.minutes),
                          y: .value("field.depth".localized, max(floor, -r.depthDisplay)))
                    .symbolSize(44)
                    .foregroundStyle(DatumProfileInk.depth)
            }
        }
        .chartXScale(domain: xDomain)
        .chartYScale(domain: yDomain)
        .chartPlotStyle { $0.clipped() }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(DiveColors.chartGrid)
                AxisValueLabel {
                    if let neg = value.as(Double.self) {
                        axisLabel("\(UnitConversion.decimal(abs(neg), fractionDigits: 0)) \(depthUnit.symbol)")
                    }
                }
            }
        }
        // 시간축 라벨은 맨 아래 차트 한 곳에만 — 수온 띠가 있으면 띠가, 없으면 수심 차트가 든다.
        .chartXAxis { timeAxis(xDomain: xDomain) }
        .chartXAxis(showsXAxis ? .visible : .hidden)
        .chartXSelection(value: $selectedMinutes)
        .chartLegend(.hidden)
    }

    // MARK: 수온 띠 (보조)

    private func temperatureStripView(points: [DatumProfileModel.PlotPoint],
                                      scale: DatumProfileModel.TemperatureScale,
                                      xDomain: ClosedRange<Double>,
                                      readout: DatumProfileModel.Readout?) -> some View {
        let runs = DatumProfileModel.temperatureRuns(points)
        let title = String(format: "log.chart.temp".localized, temperatureUnit.symbol)
        let rangeText: String = scale.tickLabels.count == 2
            ? String(format: "datum.profile.temp_range_a11y".localized, scale.tickLabels[0], scale.tickLabels[1])
            : (scale.tickLabels.first ?? "")
        return VStack(alignment: .leading, spacing: DiveSpacing.xs) {
            legend(ink: DatumProfileInk.temperature, text: title)
                .accessibilityHidden(true)
            Chart {
                ForEach(runs) { run in
                    ForEach(run.points) { p in
                        LineMark(x: .value("log.time".localized, p.minutes),
                                 y: .value("log.water_temp".localized, p.temperatureDisplay ?? 0),
                                 series: .value("run", run.id))
                            .foregroundStyle(DatumProfileInk.temperature)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                    }
                    // 앞뒤가 비어 있는 단독 샘플은 선이 안 된다 — 측정값 하나를 점으로 둔다.
                    if run.points.count == 1, let p = run.points.first {
                        PointMark(x: .value("log.time".localized, p.minutes),
                                  y: .value("log.water_temp".localized, p.temperatureDisplay ?? 0))
                            .symbolSize(16)
                            .foregroundStyle(DatumProfileInk.temperature)
                    }
                }
                if let r = readout {
                    RuleMark(x: .value("log.time".localized, r.minutes))
                        .foregroundStyle(DiveColors.iphoneLabelSecondary)
                        .lineStyle(StrokeStyle(lineWidth: 1))
                    if let v = r.temperatureDisplay {
                        PointMark(x: .value("log.time".localized, r.minutes),
                                  y: .value("log.water_temp".localized, v))
                            .symbolSize(44)
                            .foregroundStyle(DatumProfileInk.temperature)
                    }
                }
            }
            .chartXScale(domain: xDomain)
            .chartYScale(domain: scale.domain)
            .chartPlotStyle { $0.clipped() }
            .chartYAxis {
                // 눈금 = 실제 최저·최고. 라벨은 사용자 단위 기호를 붙인다(범위가 글자로 보인다).
                AxisMarks(position: .leading, values: scale.tickValues) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                        .foregroundStyle(DiveColors.chartAxis)
                    AxisValueLabel {
                        if value.index < scale.tickLabels.count {
                            axisLabel(scale.tickLabels[value.index])
                        }
                    }
                }
            }
            .chartXAxis { timeAxis(xDomain: xDomain) }
            .chartXSelection(value: $selectedMinutes)
            .chartLegend(.hidden)
            .frame(height: temperaturePlotHeight + timeAxisAllowance)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(rangeText))
            .accessibilityChartDescriptor(DatumChartAXDescriptor {
                DatumProfileModel.temperatureChartDescriptor(points: points, xDomain: xDomain,
                                                             temperatureUnit: temperatureUnit,
                                                             title: title, summary: rangeText)
            })
        }
    }

    private var noTemperatureNote: some View {
        HStack(alignment: .firstTextBaseline, spacing: DiveSpacing.xs) {
            Image(systemName: "info.circle")
                .font(DiveTypography.Phone.microLabel)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
                .accessibilityHidden(true)
            Text("datum.profile.temp_none".localized)
                .font(DiveTypography.Phone.microLabel)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, DiveSpacing.xxs)
    }

    // MARK: 축 공통

    /// 시간축 — 경과 시각 "m:ss"(스크럽 판독과 같은 형식, 로케일 문구 없음). 눈금은 `DatumProfileModel.timeTicks`
    ///   (접근성 크기는 처음·끝 둘), 라벨은 도메인 시작에서 오른쪽으로·끝에서 왼쪽으로·나머지는 눈금 아래 가운데
    ///   (`timeTickAnchor`) — 가운데 정렬만 쓰면 0:00과 끝 라벨이 카드 밖으로 반쯤 나가 빠졌다. 라벨은 잘리지 않게
    ///   fixedSize이고, 그래도 겹치면 겹치는 쪽을 숨긴다(.greedy — 잘라 내지 않는다).
    private func timeAxis(xDomain: ClosedRange<Double>) -> some AxisContent {
        AxisMarks(values: DatumProfileModel.timeTicks(domain: xDomain,
                                                      accessibilitySize: dynamicTypeSize.isAccessibilitySize,
                                                      bothEndsFit: endLabelsFit(xDomain))) { value in
            let minutes = value.as(Double.self) ?? xDomain.lowerBound
            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                .foregroundStyle(DiveColors.chartGrid)
            AxisValueLabel(anchor: Self.labelAnchor(DatumProfileModel.timeTickAnchor(minutes: minutes, domain: xDomain)),
                           collisionResolution: .greedy) {
                Text(DatumProfileModel.elapsedText(seconds: Int((minutes * 60).rounded())))
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .fixedSize()
            }
        }
    }

    /// 접근성 크기에서만 잰다 — 보통 크기는 눈금 간격이 넓어 처음·끝 판정이 필요 없다.
    private func endLabelsFit(_ xDomain: ClosedRange<Double>) -> Bool {
        guard dynamicTypeSize.isAccessibilitySize else { return true }
        func width(_ minutes: Double) -> CGFloat {
            DatumProfileModel.timeLabelWidth(DatumProfileModel.elapsedText(seconds: Int((minutes * 60).rounded())),
                                             dynamicTypeSize: dynamicTypeSize)
        }
        return DatumProfileModel.endLabelsFit(startLabelWidth: width(xDomain.lowerBound),
                                              endLabelWidth: width(xDomain.upperBound),
                                              plotWidth: chartWidth > 0 ? chartWidth - axisLabelWidth - yAxisLabelGap : 0)
    }

    private static func labelAnchor(_ a: DatumProfileModel.TimeTickAnchor) -> UnitPoint {
        switch a {
        case .leading: return .topLeading
        case .center: return .top
        case .trailing: return .topTrailing
        }
    }

    /// y축 라벨 — 두 차트가 같은 폭을 쓴다(플롯 영역의 x 정렬).
    private func axisLabel(_ text: String) -> some View {
        Text(text)
            .font(.caption2.monospacedDigit())
            .foregroundColor(DiveColors.iphoneLabelSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(width: axisLabelWidth, alignment: .trailing)
    }
}

/// 순수 함수가 만든 AXChartDescriptor를 SwiftUI에 넘기는 얇은 포장 — 보조기술이 요청할 때만 만든다.
private struct DatumChartAXDescriptor: AXChartDescriptorRepresentable {
    let make: () -> AXChartDescriptor
    func makeChartDescriptor() -> AXChartDescriptor { make() }
}
