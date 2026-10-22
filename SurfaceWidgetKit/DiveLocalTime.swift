//
//  DiveLocalTime.swift
//  SurfaceWidgetKit — 아이폰 앱·NoFlyWidget·워치 앱·DiveCoreComplications 네 타깃이 함께 컴파일하는 공유 폴더.
//
//  2.2 (lane timezone, 오너 결정 2026-09-27 §8 · §17 'dive time timezone'): 다이브 시각은 **다이브가 일어난 곳의
//  당시 현지 시각**으로 적는다. 서울로 돌아왔다고 발리에서 한 다이브의 시각이 +1시간으로 바뀌면 안 된다.
//
//  ━━━ 무엇이 문제였나 ━━━
//  로그는 절대 시각(Date) 하나만 들고 있었고, 모든 화면이 `.formatted()`로 **지금 이 기기의 시간대**에서 다시 읽었다.
//  발리(UTC+8) 10:00 다이브가 귀국 후 서울(UTC+9)에서는 11:00으로, 로그북·상세·공유 카드·워치 로그북 전부에서 바뀌었다.
//
//  ━━━ 규칙 ━━━
//  - 이 파일은 네 타깃이 모두 컴파일하는 **하나의** 표시 도우미다. 다이브 시각을 찍는 모든 화면이 여기를 지난다.
//    모든 함수가 시간대를 명시적으로 받는다 — 기본값으로 `.current`를 몰래 쓰는 포매터가 끼어들 틈을 없앤다.
//  - 표시 시간대는 DiveTimeZoneStamp.timeZone(오프셋 우선 → 식별자)이고, 모르면 이 기기 시간대다(화면이 '시간대 모름'을 말한다).
//    오프셋을 우선하는 이유: 그 순간 실제로 적용된 값이라 tz 데이터베이스가 나중에 바뀌어도 찍힌 시각이 흔들리지 않는다.
//  - `.hourCycle`을 강제하는 표기는 분을 반드시 `.minute(.twoDigits)`로 쓴다(CLAUDE.md — '10:5' 사건).
//

import Foundation

// MARK: - Display helper (the one place)

/// 다이브 시각을 글자로 만드는 **유일한** 도우미. 모든 함수가 시간대를 명시적으로 받는다 — 기본값으로 `.current`를
/// 몰래 쓰는 포매터가 다시 끼어들 틈을 없앤다.
nonisolated enum DiveLocalTime {

    /// 이 다이브를 적을 시간대 — 알면 다이브의 것, 모르면 `fallback`(이 기기).
    static func displayZone(_ stamp: DiveTimeZoneStamp, fallback: TimeZone = .current) -> TimeZone {
        stamp.timeZone ?? fallback
    }

    /// `zone`으로 맞춘 달력 — 월·연 묶음, '같은 날' 판정이 다이브 현지 날짜를 쓰게.
    static func calendar(in zone: TimeZone, base: Calendar = .current) -> Calendar {
        var cal = base
        cal.timeZone = zone
        return cal
    }

    /// 다이브 현지의 연·월·일.
    static func localDay(_ date: Date, in zone: TimeZone) -> DateComponents {
        calendar(in: zone).dateComponents([.year, .month, .day], from: date)
    }

    /// 두 순간이 각자의 현지 달력에서 같은 날인가(연·월·일 비교).
    static func isSameLocalDay(_ a: Date, in zoneA: TimeZone, _ b: Date, in zoneB: TimeZone) -> Bool {
        let x = localDay(a, in: zoneA), y = localDay(b, in: zoneB)
        return x.year == y.year && x.month == y.month && x.day == y.day
    }

    /// 임의의 `Date.FormatStyle`을 다이브 시간대로 적는다.
    static func format(_ date: Date, _ style: Date.FormatStyle, in zone: TimeZone) -> String {
        var s = style
        s.timeZone = zone
        return date.formatted(s)
    }

    /// `date(date:time:)` 스타일(예: .long + .shortened)을 다이브 시간대로.
    static func dateTime(_ date: Date,
                         date dateStyle: Date.FormatStyle.DateStyle,
                         time timeStyle: Date.FormatStyle.TimeStyle,
                         in zone: TimeZone,
                         locale: Locale = .current) -> String {
        format(date, Date.FormatStyle(date: dateStyle, time: timeStyle, locale: locale), in: zone)
    }

    /// 목록 행의 압축 표기 — '9월 5일 00:53'. 24시간제를 강제하고, 그래서 분은 반드시 두 자리다
    /// (`hourCycle`을 덮어쓴 스타일에서 `.minute()` 기본값은 9개 로케일에서 한 자리였다 — '10:5').
    static func compactDateTime(_ date: Date, in zone: TimeZone, locale: Locale = .current) -> String {
        var components = Locale.Components(locale: locale)
        components.hourCycle = .zeroToTwentyThree
        let style = Date.FormatStyle(locale: Locale(components: components))
            .month(.abbreviated).day()
            .hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
        return format(date, style, in: zone)
    }

    /// 로케일 그대로의 연·월·일·시각.
    static func yearMonthDayTime(_ date: Date, in zone: TimeZone, locale: Locale = .current) -> String {
        format(date, Date.FormatStyle(locale: locale).year().month().day().hour().minute(), in: zone)
    }

    /// 로케일 그대로의 연·월·일.
    static func yearMonthDay(_ date: Date, in zone: TimeZone, locale: Locale = .current) -> String {
        format(date, Date.FormatStyle(locale: locale).year().month().day(), in: zone)
    }

    /// 로케일 그대로의 시각(12/24시간제는 로케일).
    static func time(_ date: Date, in zone: TimeZone, locale: Locale = .current) -> String {
        format(date, Date.FormatStyle(locale: locale).hour().minute(), in: zone)
    }

    /// '9월 5일' — 월 약칭 + 일.
    static func monthDay(_ date: Date, in zone: TimeZone, locale: Locale = .current) -> String {
        format(date, Date.FormatStyle(locale: locale).month(.abbreviated).day(), in: zone)
    }

    /// '2026년 9월' — 월 전체 이름 + 연.
    static func monthYear(_ date: Date, in zone: TimeZone, locale: Locale = .current) -> String {
        format(date, Date.FormatStyle(locale: locale).year().month(.wide), in: zone)
    }

    /// 고정 24시간 'HH:mm'(로케일 무관) — 차트 막대 라벨처럼 좁은 자리의 시각.
    static func clock24(_ date: Date, in zone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    /// 템플릿 기반 짧은 날짜('MMMd' / 'yMMMd') — DateFormatter를 쓰는 호출부(워치 로그북·위젯)용.
    static func templateDate(_ date: Date, template: String, in zone: TimeZone, locale: Locale = .current) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = zone
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: date)
    }

    /// 시간대 표기 — 'GMT+8', 'GMT+5:30'(로케일 표기). 다이브 현지 시각이 이 기기와 다를 때 옆에 붙인다.
    static func zoneLabel(_ date: Date, in zone: TimeZone, locale: Locale = .current) -> String {
        var style = Date.FormatStyle(locale: locale).timeZone(.localizedGMT(.short))
        style.timeZone = zone
        return date.formatted(style)
    }

    /// 다이브 현지 시각이 `device` 시간대의 같은 순간과 다른가(오프셋 비교). 같으면 표기를 붙일 필요가 없다.
    static func differsFromDevice(_ date: Date, zone: TimeZone, device: TimeZone = .current) -> Bool {
        zone.secondsFromGMT(for: date) != device.secondsFromGMT(for: date)
    }

    /// 내보내기용 ISO 8601 현지 시각 + 오프셋 — '2026-09-26T10:30:00+08:00'. UTC도 '+00:00'으로(Z 대신) 한 형식.
    static func iso8601WithOffset(_ date: Date, in zone: TimeZone) -> String {
        let f = ISO8601DateFormatter()
        f.timeZone = zone
        f.formatOptions = [.withInternetDateTime]
        var s = f.string(from: date)
        if s.hasSuffix("Z") { s = String(s.dropLast()) + "+00:00" }
        return s
    }
}
