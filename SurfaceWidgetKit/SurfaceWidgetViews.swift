//
//  SurfaceWidgetViews.swift
//  SurfaceWidgetKit — 아이폰 NoFlyWidget과 워치 DiveCoreComplications가 함께 쓰는 위젯 뷰·타임라인.
//
//  v2.2 lane E (2026-09): 비행금지 최소 대기 / 수면 휴식 / (워치) 런처.
//
//  ━━━ 설계 ━━━
//  - 앱 두 개(아이폰·워치)도 이 파일을 컴파일한다. 호출하지는 않는다 — 단위 테스트가 ImageRenderer로 그려 보고
//    문구 폭을 재기 위해서다(익스텐션 모듈은 테스트 호스트가 될 수 없다).
//  - 문자열은 **실행 중인 번들**(Bundle.main)의 Localizable.strings에서 읽는다. 익스텐션에서는 익스텐션 번들이다
//    (NoFlyWidget/xx.lproj, DiveCoreComplications/xx.lproj — 두 곳에 같은 키가 14개 로케일로 있다).
//  - 초 단위 숫자는 `Text(timerInterval:)` / `Text(_:style: .timer)`가 스스로 센다. 타임라인에는 시 단위 표기와
//    상태 전환 시각만 넣는다(SurfaceWidgetLogic.timelineDates) — 리로드 없이 48 h를 버틴다.
//  - 최소 대기는 **올림**, 수면 휴식은 **내림**으로 짧게 표기한다. 어느 쪽도 실제보다 '덜 기다려도 된다'로
//    읽히지 않는 방향이다.
//  - 의미색은 상태 뒤에만 둔다: 대기 중 = Stop Amber, 수면 휴식 = Pressure Cyan, 종료 = 중립.
//    종료에 Clearance Green이나 체크마크를 쓰지 않는다 — '비행해도 된다'는 판정으로 읽힌다.
//  - 상태마다 무엇을 그리는지(문구 키·타이머 방향·색 토큰)는 뷰가 정하지 않는다 — 순수 함수
//    `SurfaceWidgetLogic.presentation`이 정하고(표 테스트), 뷰는 그 값을 그리기만 한다. 초 단위 타이머는
//    `SurfaceWidgetText.primaryText` 한 곳에서만 만든다.
//

import SwiftUI
import WidgetKit

// MARK: - Tokens

/// 위젯은 별도 프로세스라 앱의 SlateColors를 import할 수 없다 — 값은 SlateTokens(다크)와 같다
///   (SurfaceWidgetContractTests가 hex를 대조한다). 위젯 배경은 Live Activity와 같은 Abyss 단색.
nonisolated enum SurfaceWidgetTokens {
    static let abyss = Color(red: 0x06 / 255.0, green: 0x10 / 255.0, blue: 0x18 / 255.0)   // Abyss #061018
    static let current = Color(red: 0x16 / 255.0, green: 0xC7 / 255.0, blue: 0xD9 / 255.0) // Pressure Cyan #16C7D9
    static let caution = Color(red: 0xFF / 255.0, green: 0xB2 / 255.0, blue: 0x24 / 255.0) // Stop Amber #FFB224
    static let label = Color.white
    static let label2 = Color.white.opacity(0.78)
    static let label3 = Color.white.opacity(0.60)
    static let hairline = Color.white.opacity(0.14)

    // 글자 크기 — 테스트가 이 값으로 14개 로케일 폭을 잰다(SurfaceWidgetTextFitTests).
    static let headerSize: CGFloat = 12
    static let headerIconSize: CGFloat = 11
    static let headerMinScale: CGFloat = 0.8
    static let rectValueSize: CGFloat = 22
    static let rectStateSize: CGFloat = 15
    static let rectDetailSize: CGFloat = 13
    static let circularValueSize: CGFloat = 12
    static let circularIconSize: CGFloat = 11
    static let smallValueSize: CGFloat = 30
    static let smallStateSize: CGFloat = 17
    static let smallDetailSize: CGFloat = 13
    static let footerSize: CGFloat = 12

    /// 머리줄·게이지 틴트 — 중립은 보조 라벨색(판정색 없음).
    static func headerColor(_ tone: SurfaceWidgetTone) -> Color {
        switch tone {
        case .caution: return caution
        case .current: return current
        case .neutral: return label2
        }
    }

    /// 큰 값의 색 — 중립(상태 문구)은 흰색.
    static func valueColor(_ tone: SurfaceWidgetTone) -> Color {
        switch tone {
        case .caution: return caution
        case .current: return current
        case .neutral: return label
        }
    }
}

/// 위젯 문자열 조회.
nonisolated enum SurfaceWidgetText {
    /// 조회 번들 — 익스텐션에서는 항상 Bundle.main(익스텐션 번들). 렌더 테스트만 저장소의 lproj로 바꿔 끼운다.
    nonisolated(unsafe) static var bundle: Bundle = .main

    static func t(_ key: String) -> String {
        NSLocalizedString(key, tableName: nil, bundle: bundle, value: key, comment: "DiveCore surface widget")
    }

    static func format(_ key: String, _ args: CVarArg...) -> String {
        String(format: t(key), locale: .current, arguments: args)
    }

    /// 짧은 시간 표기(원형·코너) — 1순위는 지역화 단위, 폭이 모자라면 숫자만.
    static func compact(_ time: SurfaceWidgetCompactTime) -> (full: String, bare: String) {
        switch time {
        case .hours(let h): return (format("widget.compact.hours_fmt", h), "\(h)")
        case .underOneHour: return (t("widget.compact.under_hour"), "<1")
        }
    }

    /// '18 m · 42 min' — 마지막 다이브 요약.
    static func lastDiveSummary(_ s: SurfaceWidgetSnapshot?) -> String? {
        guard let s, let depth = s.lastDiveMaxDepthMeters, let dur = s.lastDiveDurationSeconds else { return nil }
        return SurfaceWidgetFormat.depth(meters: depth, usesFeet: s.usesFeet)
            + " · " + format("widget.duration_min_fmt", SurfaceWidgetFormat.durationMinutes(dur))
    }

    /// 큰 값 자리의 Text — **이 파일에서 초 단위 타이머를 만드는 유일한 곳**이다(SurfaceWidgetPresentationTests가
    ///   소스로 고정). 최소 대기는 줄어들고(countsDown: true) 수면 휴식은 늘어난다(.timer 스타일).
    static func primaryText(_ primary: SurfaceWidgetPrimary, now: Date) -> Text {
        switch primary {
        case .countdown(let end):
            // 범위의 하한이 상한을 넘으면 ClosedRange가 멈춘다 — 대기 중 상태에선 end > now지만 방어한다.
            return Text(timerInterval: now...max(now, end), countsDown: true)
        case .countUp(let since):
            return Text(since, style: .timer)
        case .state(let key):
            return Text(t(key))
        }
    }

    /// 세부 줄 문자열. 요약이 없는 `.lastDiveSummary`는 nil(그리지 않는다).
    static func detail(_ detail: SurfaceWidgetDetail, snapshot: SurfaceWidgetSnapshot?) -> String? {
        switch detail {
        case .time(let key, let date): return format(key, SurfaceWidgetFormat.shortTime(date))
        case .lastDiveSummary: return lastDiveSummary(snapshot)
        }
    }

    /// 잠금화면 인라인 한 줄 — 문구 키들 + (있으면) 타이머.
    static func inline(_ p: SurfaceWidgetPresentation, now: Date) -> Text {
        let words = p.inlineKeys.map { t($0) }.joined(separator: " ")
        guard let timer = p.inlineTimer else { return Text(words) }
        return Text(words + " ") + primaryText(timer, now: now)
    }
}

// MARK: - Timeline

nonisolated struct SurfaceWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: SurfaceWidgetSnapshot?

    /// 워치 Smart Stack·잠금화면 우선순위 — 최소 대기 중에만 높인다.
    var relevance: TimelineEntryRelevance? {
        if case .active = SurfaceWidgetLogic.minimumWait(snapshot, now: date) {
            return TimelineEntryRelevance(score: 1)
        }
        return nil
    }

    /// 위젯 갤러리·placeholder용 예시 — 실제 기록처럼 보이지 않게 둥근 값(대기 14 h, 휴식 1 h 40 m).
    static func sample(now: Date = Date()) -> SurfaceWidgetEntry {
        let lastEnd = now.addingTimeInterval(-100 * 60)
        return SurfaceWidgetEntry(date: now, snapshot: SurfaceWidgetSnapshot(
            minimumWaitEnd: lastEnd.addingTimeInterval(18 * 3600),
            lastDiveEnd: lastEnd,
            lastDiveStart: lastEnd.addingTimeInterval(-45 * 60),
            lastDiveMaxDepthMeters: 18,
            lastDiveDurationSeconds: 45 * 60))
    }
}

nonisolated struct SurfaceWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> SurfaceWidgetEntry {
        .sample()
    }

    func getSnapshot(in context: Context, completion: @escaping (SurfaceWidgetEntry) -> Void) {
        if context.isPreview {
            completion(.sample())
        } else {
            completion(SurfaceWidgetEntry(date: Date(), snapshot: SurfaceWidgetStore.load()))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SurfaceWidgetEntry>) -> Void) {
        let now = Date()
        let snapshot = SurfaceWidgetStore.load()
        let entries = SurfaceWidgetLogic.timelineDates(for: snapshot, now: now)
            .map { SurfaceWidgetEntry(date: $0, snapshot: snapshot) }
        // 앱이 새 값을 쓰면 WidgetCenter로 리로드한다 — 남은 전환이 없으면 스스로 깨어날 이유가 없다.
        let policy: TimelineReloadPolicy = SurfaceWidgetLogic.reloadDate(for: snapshot, now: now)
            .map { .after($0) } ?? .never
        completion(Timeline(entries: entries, policy: policy))
    }
}

// MARK: - Families

nonisolated enum SurfaceWidgetFamilies {
    #if os(watchOS)
    static let supported: [WidgetFamily] = [.accessoryCircular, .accessoryRectangular, .accessoryCorner, .accessoryInline]
    #else
    static let supported: [WidgetFamily] = [.systemSmall, .systemMedium,
                                            .accessoryCircular, .accessoryRectangular, .accessoryInline]
    #endif
}

// MARK: - Shared pieces

/// 머리줄 — 기호 + 대문자 제목. 잠금화면/컴플리케이션의 강조 틴트를 받는다.
struct SurfaceWidgetHeader: View {
    let systemImage: String
    let title: String
    let tint: Color

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: systemImage)
                .font(.system(size: SurfaceWidgetTokens.headerIconSize, weight: .semibold))
            Text(title)
                .font(.system(size: SurfaceWidgetTokens.headerSize, weight: .semibold))
                .lineLimit(1)
                // 홈 화면 소형(내용 폭 ≈ 123 pt)에서 긴 제목(de OBERFLÄCHENPAUSE 130 pt)을 자르지 않고 줄인다 —
                //   최소 0.8배 = 9.6 pt. 잠금화면·워치 직사각형(133 pt 이상)에서는 14개 로케일 모두 원래 크기로 들어간다.
                .minimumScaleFactor(SurfaceWidgetTokens.headerMinScale)
        }
        .foregroundStyle(tint)
        .widgetAccentable()
        .accessibilityElement(children: .combine)
    }
}

/// 원형·코너의 짧은 시간 — 지역화 단위가 들어가지 않으면 숫자만(잘림 대신 단위를 뺀다).
struct SurfaceCompactTimeText: View {
    let time: SurfaceWidgetCompactTime

    var body: some View {
        let text = SurfaceWidgetText.compact(time)
        ViewThatFits(in: .horizontal) {
            Text(text.full)
            Text(text.bare)
        }
        .font(.system(size: SurfaceWidgetTokens.circularValueSize, weight: .semibold))
        .monospacedDigit()
        .lineLimit(1)
    }
}

/// 원형 자리의 기호 + 한 줄 값. `ring`이 있으면 남은 비율 링을 두른다(12시 방향에서 시계 방향, 1 = 가득).
///   시스템 Gauge(.accessoryCircular)를 쓰지 않는 이유: 렌더 확인에서 '<1h'와 값 0일 때 가운데 라벨이 사라졌다 —
///   최소 대기의 마지막 한 시간에 숫자가 없는 링만 남는다. 직접 그린 링은 모든 상태에서 같은 배치를 보장한다.
///   VoiceOver는 기호와 '18h'만으로는 무엇의 시간인지 알 수 없다 — 제목을 라벨로, 값을 값으로 읽힌다.
struct SurfaceCircularStack<Value: View>: View {
    let systemImage: String
    var ring: Double? = nil
    var ringTint: Color = SurfaceWidgetTokens.label
    let voiceOverTitle: String
    let voiceOverValue: Text
    @ViewBuilder let value: () -> Value

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            if let ring {
                Group {
                    Circle()
                        .stroke(SurfaceWidgetTokens.label.opacity(0.22), lineWidth: 3.5)
                    if ring > 0 {
                        Circle()
                            .trim(from: 0, to: min(1, ring))
                            .stroke(ringTint, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .widgetAccentable()
                    }
                }
                .padding(2.5)
            }
            VStack(spacing: 1) {
                Image(systemName: systemImage)
                    .font(.system(size: SurfaceWidgetTokens.circularIconSize, weight: .semibold))
                    .widgetAccentable()
                value()
                    .font(.system(size: SurfaceWidgetTokens.circularValueSize, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(voiceOverTitle))
        .accessibilityValue(voiceOverValue)
    }
}

/// 직사각형(잠금화면·워치) — 머리줄 + 큰 값 + 세부 줄. 두 위젯 종류가 같은 배치를 쓴다.
struct SurfaceRectangularBody: View {
    let systemImage: String
    let title: String
    let presentation: SurfaceWidgetPresentation
    let entry: SurfaceWidgetEntry

    var body: some View {
        let p = presentation
        VStack(alignment: .leading, spacing: 1) {
            SurfaceWidgetHeader(systemImage: systemImage, title: title,
                                tint: SurfaceWidgetTokens.headerColor(p.tone))
            if p.primary.isState {
                SurfaceWidgetText.primaryText(p.primary, now: entry.date)
                    .font(.system(size: SurfaceWidgetTokens.rectStateSize, weight: .semibold))
                    .foregroundStyle(SurfaceWidgetTokens.valueColor(p.primary.tone))
                    .lineLimit(1)
            } else {
                SurfaceWidgetText.primaryText(p.primary, now: entry.date)
                    .font(.system(size: SurfaceWidgetTokens.rectValueSize, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(SurfaceWidgetTokens.valueColor(p.primary.tone))
                    .lineLimit(1)
            }
            if let detail = SurfaceWidgetText.detail(p.detail, snapshot: entry.snapshot) {
                Text(detail)
                    .font(.system(size: SurfaceWidgetTokens.rectDetailSize))
                    .foregroundStyle(SurfaceWidgetTokens.label2)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Minimum wait

struct SurfaceMinimumWaitView: View {
    let entry: SurfaceWidgetEntry
    let family: WidgetFamily

    private var state: SurfaceWidgetMinimumWait { SurfaceWidgetLogic.minimumWait(entry.snapshot, now: entry.date) }
    private var presentation: SurfaceWidgetPresentation { SurfaceWidgetLogic.presentation(state) }
    private var title: String { SurfaceWidgetText.t("widget.min_wait.title") }

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryInline: inline
        #if os(watchOS)
        case .accessoryCorner: corner
        #endif
        #if os(iOS)
        case .systemSmall: SurfaceSmallBody(systemImage: "airplane", title: title, presentation: presentation, entry: entry)
        case .systemMedium: SurfaceMediumView(entry: entry)
        #endif
        default: SurfaceRectangularBody(systemImage: "airplane", title: title, presentation: presentation, entry: entry)
        }
    }

    /// 원형·코너의 짧은 값 — 대기 중 = 올림 시간, 종료 = 0 h, 없음 = nil(대시).
    private var compactValue: SurfaceWidgetCompactTime? {
        switch state {
        case .active(_, let end): return SurfaceWidgetLogic.compactRemaining(until: end, now: entry.date) ?? .underOneHour
        case .ended: return .hours(0)
        case .none: return nil
        }
    }

    /// VoiceOver 값 — 대기 중이면 남은 시간, 아니면 상태 문구('최소 대기 종료' / '기록된 대기 없음').
    private var voiceOverValue: Text {
        if case .active = state, let compactValue { return Text(SurfaceWidgetText.compact(compactValue).full) }
        return SurfaceWidgetText.primaryText(presentation.primary, now: entry.date)
    }

    // 원형: 남은 비율 게이지 + 올림 시간(대기 중) / 0 h(종료) / 기호만(없음)
    @ViewBuilder private var circular: some View {
        switch state {
        case .active(let start, let end):
            SurfaceCircularStack(systemImage: "airplane",
                                 ring: SurfaceWidgetLogic.remainingFraction(start: start, end: end, now: entry.date),
                                 ringTint: SurfaceWidgetTokens.headerColor(presentation.tone),
                                 voiceOverTitle: title, voiceOverValue: voiceOverValue) {
                SurfaceCompactTimeText(time: compactValue ?? .underOneHour)
            }
        case .ended:
            // 빈 링 + '0 h' — 남은 최소 대기 0. 체크마크·해제색은 쓰지 않는다(판정으로 읽힌다).
            SurfaceCircularStack(systemImage: "airplane", ring: 0,
                                 voiceOverTitle: title, voiceOverValue: voiceOverValue) {
                SurfaceCompactTimeText(time: .hours(0))
            }
        case .none:
            SurfaceCircularStack(systemImage: "airplane",
                                 voiceOverTitle: title, voiceOverValue: voiceOverValue) {
                Text(verbatim: "–")
            }
        }
    }

    private var inline: some View {
        Label {
            SurfaceWidgetText.inline(presentation, now: entry.date)
        } icon: {
            Image(systemName: "airplane")
        }
    }

    #if os(watchOS)
    private var corner: some View {
        Image(systemName: "airplane")
            .font(.system(size: 20, weight: .semibold))
            .widgetAccentable()
            .widgetLabel {
                if let compactValue {
                    Text(SurfaceWidgetText.compact(compactValue).full)
                } else {
                    Text(verbatim: "–")
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(title))
            .accessibilityValue(voiceOverValue)
    }
    #endif
}

// MARK: - Surface interval

struct SurfaceIntervalView: View {
    let entry: SurfaceWidgetEntry
    let family: WidgetFamily

    private var state: SurfaceWidgetSurfaceInterval { SurfaceWidgetLogic.surfaceInterval(entry.snapshot, now: entry.date) }
    private var presentation: SurfaceWidgetPresentation { SurfaceWidgetLogic.presentation(state) }
    private var title: String { SurfaceWidgetText.t("widget.si.title") }

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryInline: inline
        #if os(watchOS)
        case .accessoryCorner: corner
        #endif
        #if os(iOS)
        case .systemSmall: SurfaceSmallBody(systemImage: "water.waves", title: title, presentation: presentation, entry: entry)
        case .systemMedium: SurfaceMediumView(entry: entry)
        #endif
        default: SurfaceRectangularBody(systemImage: "water.waves", title: title, presentation: presentation, entry: entry)
        }
    }

    /// 원형·코너의 짧은 값 — 1 h 이상이면 내림 시간, 1 h 미만이면 초 타이머, 48 h 초과·없음은 문구·대시.
    @ViewBuilder private var compactValue: some View {
        switch state {
        case .since(let start):
            if let hours = SurfaceWidgetLogic.elapsedWholeHours(since: start, now: entry.date) {
                SurfaceCompactTimeText(time: .hours(hours))
            } else {
                SurfaceWidgetText.primaryText(presentation.primary, now: entry.date)
            }
        case .beyondWindow:
            ViewThatFits(in: .horizontal) {
                Text(SurfaceWidgetText.t("widget.compact.over_48h"))
                Text(verbatim: "48+")
            }
        case .none:
            Text(verbatim: "–")
        }
    }

    /// VoiceOver 값 — 경과 시간(시 단위 또는 타이머), 아니면 상태 문구.
    private var voiceOverValue: Text {
        if case .since(let start) = state,
           let hours = SurfaceWidgetLogic.elapsedWholeHours(since: start, now: entry.date) {
            return Text(SurfaceWidgetText.compact(.hours(hours)).full)
        }
        return SurfaceWidgetText.primaryText(presentation.primary, now: entry.date)
    }

    private var circular: some View {
        SurfaceCircularStack(systemImage: "water.waves",
                             voiceOverTitle: title, voiceOverValue: voiceOverValue) {
            compactValue
        }
    }

    private var inline: some View {
        Label {
            SurfaceWidgetText.inline(presentation, now: entry.date)
        } icon: {
            Image(systemName: "water.waves")
        }
    }

    #if os(watchOS)
    private var corner: some View {
        Image(systemName: "water.waves")
            .font(.system(size: 18, weight: .semibold))
            .widgetAccentable()
            .widgetLabel {
                switch state {
                case .since(let start):
                    if let hours = SurfaceWidgetLogic.elapsedWholeHours(since: start, now: entry.date) {
                        Text(SurfaceWidgetText.compact(.hours(hours)).full)
                    } else {
                        SurfaceWidgetText.primaryText(presentation.primary, now: entry.date)
                    }
                case .beyondWindow:
                    Text(SurfaceWidgetText.t("widget.compact.over_48h"))
                case .none:
                    Text(verbatim: "–")
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(title))
            .accessibilityValue(voiceOverValue)
    }
    #endif
}

// MARK: - Home screen pieces (iOS)

#if os(iOS)
/// 소형 — 머리줄 + 본문 + 마지막 다이브 꼬리줄. 두 위젯 종류가 같은 배치를 쓴다.
///   소형은 꼬리줄에 날짜를 싣지 않는다 — '마지막 다이브 · 날짜'는 소형 폭(≈123 pt)을 넘는 로케일이 있다(중형만 날짜).
struct SurfaceSmallBody: View {
    let systemImage: String
    let title: String
    let presentation: SurfaceWidgetPresentation
    let entry: SurfaceWidgetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SurfaceWidgetHeader(systemImage: systemImage, title: title,
                                tint: SurfaceWidgetTokens.headerColor(presentation.tone))
            Spacer(minLength: 0)
            SurfaceHomeBlock(entry: entry, presentation: presentation, valueSize: SurfaceWidgetTokens.smallValueSize)
            Spacer(minLength: 0)
            SurfaceLastDiveFooter(snapshot: entry.snapshot, showsDate: false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// 홈 화면 본문(소형·중형 공용) — 큰 값 + 시각 세부 줄. 요약은 꼬리줄이 싣으므로 여기선 그리지 않는다.
struct SurfaceHomeBlock: View {
    let entry: SurfaceWidgetEntry
    let presentation: SurfaceWidgetPresentation
    let valueSize: CGFloat

    var body: some View {
        let p = presentation
        VStack(alignment: .leading, spacing: 2) {
            if p.primary.isState {
                // 상태 문구는 두 줄까지(단어 폭은 SurfaceWidgetTextFitTests가 잰다).
                SurfaceWidgetText.primaryText(p.primary, now: entry.date)
                    .font(.system(size: SurfaceWidgetTokens.smallStateSize, weight: .semibold))
                    .foregroundStyle(SurfaceWidgetTokens.valueColor(p.primary.tone))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                SurfaceWidgetText.primaryText(p.primary, now: entry.date)
                    .font(.system(size: valueSize, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(SurfaceWidgetTokens.valueColor(p.primary.tone))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            if case .time = p.detail, let detail = SurfaceWidgetText.detail(p.detail, snapshot: entry.snapshot) {
                Text(detail)
                    .font(.system(size: SurfaceWidgetTokens.smallDetailSize))
                    .foregroundStyle(SurfaceWidgetTokens.label2)
                    .lineLimit(1)
            }
        }
    }
}

/// '마지막 다이브 · 9월 26일 / 18 m · 45 min'
struct SurfaceLastDiveFooter: View {
    let snapshot: SurfaceWidgetSnapshot?
    let showsDate: Bool

    var body: some View {
        if let summary = SurfaceWidgetText.lastDiveSummary(snapshot) {
            VStack(alignment: .leading, spacing: 0) {
                Text(headline)
                    .foregroundStyle(SurfaceWidgetTokens.label3)
                Text(summary)
                    .foregroundStyle(SurfaceWidgetTokens.label2)
            }
            .font(.system(size: SurfaceWidgetTokens.footerSize))
            .lineLimit(1)
        }
    }

    private var headline: String {
        let base = SurfaceWidgetText.t("widget.last_dive")
        guard showsDate, let start = snapshot?.lastDiveStart else { return base }
        // 2.2 (lane timezone): 다이브 현지 날짜(스냅샷에 시간대가 없으면 이 기기).
        let zone = DiveLocalTime.displayZone(snapshot?.lastDiveTimeZone ?? .unknown)
        return base + " · " + SurfaceWidgetFormat.shortDate(start, timeZone: zone)
    }
}

/// 중형 — 최소 대기 | 수면 휴식 두 칸 + 마지막 다이브. 두 위젯 종류가 같은 배치를 쓴다.
struct SurfaceMediumView: View {
    let entry: SurfaceWidgetEntry

    var body: some View {
        let wait = SurfaceWidgetLogic.presentation(SurfaceWidgetLogic.minimumWait(entry.snapshot, now: entry.date))
        let interval = SurfaceWidgetLogic.presentation(SurfaceWidgetLogic.surfaceInterval(entry.snapshot, now: entry.date))
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    SurfaceWidgetHeader(systemImage: "airplane",
                                        title: SurfaceWidgetText.t("widget.min_wait.title"),
                                        tint: SurfaceWidgetTokens.headerColor(wait.tone))
                    SurfaceHomeBlock(entry: entry, presentation: wait, valueSize: 24)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Rectangle()
                    .fill(SurfaceWidgetTokens.hairline)
                    .frame(width: 1)
                VStack(alignment: .leading, spacing: 6) {
                    SurfaceWidgetHeader(systemImage: "water.waves",
                                        title: SurfaceWidgetText.t("widget.si.title"),
                                        tint: SurfaceWidgetTokens.headerColor(interval.tone))
                    SurfaceHomeBlock(entry: entry, presentation: interval, valueSize: 24)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer(minLength: 0)
            SurfaceLastDiveFooter(snapshot: entry.snapshot, showsDate: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
#endif

// MARK: - Launcher (watchOS)

#if os(watchOS)
/// 다이브 전에 앱을 여는 단순 컴플리케이션 — 수치 없음(비행금지·수심 판정과 무관).
struct SurfaceLauncherView: View {
    let family: WidgetFamily

    var body: some View {
        switch family {
        case .accessoryCorner:
            Image(systemName: "water.waves")
                .font(.system(size: 20, weight: .semibold))
                .widgetAccentable()
                .widgetLabel { Text(verbatim: "DiveCore") }
        case .accessoryRectangular:
            HStack(spacing: 8) {
                Image(systemName: "water.waves")
                    .font(.system(size: 26, weight: .semibold))
                    .widgetAccentable()
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: "DiveCore")
                        .font(.system(size: 17, weight: .semibold))
                        .lineLimit(1)
                    Text(SurfaceWidgetText.t("widget.launcher.subtitle"))
                        .font(.system(size: SurfaceWidgetTokens.rectDetailSize))
                        .foregroundStyle(SurfaceWidgetTokens.label2)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .accessoryInline:
            Label { Text(verbatim: "DiveCore") } icon: { Image(systemName: "water.waves") }
        default:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "water.waves")
                    .font(.system(size: 22, weight: .semibold))
                    .widgetAccentable()
            }
        }
    }
}
#endif

// MARK: - Widget configurations

/// 비행금지 최소 대기 위젯/컴플리케이션.
struct SurfaceMinimumWaitWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SurfaceWidgetKind.minimumWait, provider: SurfaceWidgetProvider()) { entry in
            SurfaceMinimumWaitEntryView(entry: entry)
        }
        .configurationDisplayName(SurfaceWidgetText.t("widget.min_wait.gallery_name"))
        .description(SurfaceWidgetText.t("widget.min_wait.gallery_desc"))
        .supportedFamilies(SurfaceWidgetFamilies.supported)
    }
}

struct SurfaceMinimumWaitEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SurfaceWidgetEntry

    var body: some View {
        SurfaceMinimumWaitView(entry: entry, family: family)
            .widgetURL(SurfaceWidgetDeepLink.minimumWait)
            .containerBackground(SurfaceWidgetTokens.abyss, for: .widget)
    }
}

/// 수면 휴식 위젯/컴플리케이션.
struct SurfaceIntervalWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SurfaceWidgetKind.surfaceInterval, provider: SurfaceWidgetProvider()) { entry in
            SurfaceIntervalEntryView(entry: entry)
        }
        .configurationDisplayName(SurfaceWidgetText.t("widget.si.gallery_name"))
        .description(SurfaceWidgetText.t("widget.si.gallery_desc"))
        .supportedFamilies(SurfaceWidgetFamilies.supported)
    }
}

struct SurfaceIntervalEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SurfaceWidgetEntry

    var body: some View {
        SurfaceIntervalView(entry: entry, family: family)
            .widgetURL(SurfaceWidgetDeepLink.surfaceInterval)
            .containerBackground(SurfaceWidgetTokens.abyss, for: .widget)
    }
}

#if os(watchOS)
/// 런처 컴플리케이션 — 타임라인이 필요 없다(항목 1개, 리로드 안 함).
nonisolated struct SurfaceLauncherProvider: TimelineProvider {
    struct Entry: TimelineEntry { let date: Date }
    func placeholder(in context: Context) -> Entry { Entry(date: Date()) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry(date: Date())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [Entry(date: Date())], policy: .never))
    }
}

struct DiveCoreLauncherWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SurfaceWidgetKind.launcher, provider: SurfaceLauncherProvider()) { _ in
            DiveCoreLauncherEntryView()
        }
        .configurationDisplayName(SurfaceWidgetText.t("widget.launcher.gallery_name"))
        .description(SurfaceWidgetText.t("widget.launcher.gallery_desc"))
        .supportedFamilies(SurfaceWidgetFamilies.supported)
    }
}

struct DiveCoreLauncherEntryView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        SurfaceLauncherView(family: family)
            .widgetURL(SurfaceWidgetDeepLink.launcher)
            .containerBackground(SurfaceWidgetTokens.abyss, for: .widget)
    }
}
#endif
