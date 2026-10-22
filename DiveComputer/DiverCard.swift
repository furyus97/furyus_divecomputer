//
//  DiverCard.swift
//  DiveComputer (iPhone)
//
//  2.2 (lane F): 다이버 카드 — 다이브숍 카운터에서 보여 줄 자격·이력 요약. 이 파일은 순수 계산과 사진 저장소만 둔다.
//
//  무엇이 어디에 있나:
//   · 이름·자격 단체·등급 — 기존 UserProfile(iCloud 프로필과 동기화되는 기존 필드 그대로).
//   · 자격증 번호·취득일 — UserProfile의 새 필드, **이 기기 전용**(CloudKit 레코드에 매핑하지 않는다).
//     공유 이미지에는 번호가 **기본으로 빠진다** — 사용자가 켜면 들어가고 마지막 선택을 기억한다(DiverCardSharePreferences).
//   · 카드 앞/뒤 사진 — Application Support/DiverCard/ 의 파일, **기기 백업 포함**, 축소·재압축본만(아래 결정).
//   · 다이브 이력 — 로그에서 매번 계산한다(DiverHistoryStats). 저장하지 않는다.
//
//  사진 저장 결정(오너 결정 2026-09-27 §10 — 2.2 레인 F 초판의 '백업 제외'를 뒤집었다):
//   · 기기 백업에서 **빼지 않는다** — 새 iPhone에서도 카드 사진이 남아야 한다. 초판은 '다시 찍을 수 있는 신분 문서 이미지'라며
//     `isExcludedFromBackup = true`를 달았고, 그 표시는 저장·시작 시 정비(maintainStoredPhotos)가 지운다.
//   · 원본 대용량 사진을 그대로 두지 않는다 — 긴 변 `maxPixelLength` px, JPEG 품질 `jpegQuality`(용량 상한 `targetMaxBytes`까지
//     품질을 낮춘다). 초판(1800 px · 0.85)으로 저장된 사진은 시작 시 한 번 다시 줄인다 — 새 파일을 먼저 쓰고 검증한 뒤 교체하며,
//     새 파일이 생기기 전에는 원본을 지우지 않는다.
//   · 쓰기는 여전히 `.completeFileProtection`(잠금 중 복호화 불가 — 카드는 화면을 켠 채로만 본다).
//   · iCloud 비공개 DB 자산 동기화도 결정이 허용하지만 새 레코드 타입이 필요하다 → `DiverCardCloudSync` 게이트(배포 전 false).
//   Documents가 아니라 Application Support인 이유: 파일 앱 공유 대상도 아니고, 사용자 문서도 아니다.
//   계정 삭제는 `deleteAll()`로 폴더째 지운다(AuthManager).
//

import Foundation
import ImageIO
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Dive history (pure)

/// 카드의 다이브 이력 — 로그에서 유도. 값이 없으면 nil(화면은 '—'), 0을 측정값처럼 찍지 않는다.
struct DiverHistoryStats: Equatable {
    /// 스쿠버 로그 수(프리다이빙 세션 제외 — 다이브숍이 묻는 '로그 다이브 수').
    var scubaDiveCount: Int = 0
    /// 스쿠버 총 잠수 시간(s).
    var scubaBottomTime: TimeInterval = 0
    /// 가장 깊은 스쿠버 다이브(m). 스쿠버 수심이 없으면 nil.
    var deepestScubaM: Double? = nil
    /// 가장 최근 다이브(모드 무관)의 시작 시각.
    var lastDiveDate: Date? = nil
    /// 2.2 (lane timezone): 그 다이브의 표시 시간대(다이브 현지) — 카드의 '최근 다이브' 날짜를 현지 날짜로 적는다.
    var lastDiveTimeZone: TimeZone? = nil

    /// '최근 다이브' 칸의 글자 — 다이브 현지 날짜. 없으면 nil(화면은 '—').
    var lastDiveText: String? {
        lastDiveDate.map { DiveLocalTime.dateTime($0, date: .abbreviated, time: .omitted, in: lastDiveTimeZone ?? .current) }
    }

    /// 프리다이빙 세션 수.
    var freediveSessionCount: Int = 0
    /// 수심 종목(CWT/CWTB/FIM) 최대 수심(m). 불완전(센서 손실) 잠수는 기록이 아니다.
    var freediveDeepestM: Double? = nil
    /// STA 최장 정지 시간(s).
    var freediveLongestStaticSec: TimeInterval? = nil
    /// DYN/DNF 최장 **실측** 거리(랩 × 풀 길이) — 기록 당시 풀 단위로 되돌린 정수와 그 단위 기호.
    var freediveLongestDistance: Int? = nil
    var freediveLongestDistanceUnit: String? = nil

    var hasAnyDive: Bool { scubaDiveCount > 0 || freediveSessionCount > 0 }
    var hasFreedivePB: Bool {
        freediveDeepestM != nil || freediveLongestStaticSec != nil || freediveLongestDistance != nil
    }

    static func compute(_ logs: [DiveLog]) -> DiverHistoryStats {
        var s = DiverHistoryStats()
        if let last = logs.max(by: { $0.date < $1.date }) {
            s.lastDiveDate = last.date
            s.lastDiveTimeZone = last.displayTimeZone
        }

        let scuba = logs.filter { ($0.diveMode ?? .scuba) != .freedive }
        s.scubaDiveCount = scuba.count
        s.scubaBottomTime = scuba.reduce(0) { $0 + max(0, $1.duration.isFinite ? $1.duration : 0) }
        if let deepest = scuba.map(\.maxDepth).max(), deepest > 0.05 { s.deepestScubaM = deepest }

        let freedive = logs.filter { ($0.diveMode ?? .scuba) == .freedive }
        s.freediveSessionCount = freedive.count

        var bestDepth: Double = 0
        var bestHold: TimeInterval = 0
        var bestDistanceMeters: Double = 0
        var bestDistanceSub: FreediveSubDive? = nil
        for log in freedive {
            let tag = log.freediveDiscipline ?? ""
            let subs = (log.freediveSubDives ?? []).filter { $0.incomplete != true }
            // 수심: 수심을 쓰는 세션만(로그북·상세와 같은 LogHeadline.usesDepth). 서브잠수 기록이 있으면 그것, 없으면 세션 최대.
            if LogHeadline.usesDepth(log) {
                let subMax = subs.map(\.maxDepth).max()
                let candidate = subMax ?? ((log.freediveSubDives ?? []).isEmpty ? log.maxDepth : 0)
                bestDepth = max(bestDepth, candidate)
            }
            // 정지: STA 태그 세션의 서브잠수만 — DYN의 잠수 시간은 정지 기록이 아니다.
            if tag == "STA" {
                bestHold = max(bestHold, subs.map(\.duration).max() ?? 0)
            }
            // 거리: 랩을 입력한 실측만(LogHeadline.longestMeasuredDistance와 같은 판정). 구버전 '목표값'은 제외.
            for sub in subs where (sub.lapCount ?? 0) > 0 {
                let meters = sub.distance ?? 0
                if meters > bestDistanceMeters {
                    bestDistanceMeters = meters
                    bestDistanceSub = sub
                }
            }
        }
        if bestDepth > 0.05 { s.freediveDeepestM = bestDepth }
        if bestHold > 0 { s.freediveLongestStaticSec = bestHold }
        if let sub = bestDistanceSub, bestDistanceMeters > 0 {
            s.freediveLongestDistance = LogHeadline.inPoolUnit(bestDistanceMeters, sub)
            s.freediveLongestDistanceUnit = LogHeadline.poolUnitSymbol(sub)
        }
        return s
    }
}

// MARK: - Card text (pure)

/// 카드 앞면에 찍는 문자열 — 값이 없으면 nil(칸을 그리지 않거나 '미설정'으로).
enum DiverCardText {
    /// '단체 · 등급' — 등급은 저장값(영문 tag)이 아니라 피커와 같은 번역 이름(MeView 배지와 같은 규칙).
    static func certification(agency: String, storedLevel: String) -> String? {
        let level = storedLevel.isEmpty ? "" : UserProfile.certLevelDisplayName(forStoredTag: storedLevel)
        let parts = [agency.trimmingCharacters(in: .whitespaces), level].filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func certNumber(_ raw: String) -> String? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    /// 취득일 — 로케일의 날짜(시각 없음). 저장값은 달력 날짜(그날 12:00 UTC)라 UTC로 찍는다(DiverCertDate).
    static func certDate(_ date: Date?, locale: Locale = .current) -> String? {
        guard let date else { return nil }
        return DiverCertDate.format(date, locale: locale)
    }

    /// 이니셜(아바타 대체) — 이름의 앞 두 단어 첫 글자.
    static func initials(_ name: String) -> String {
        let parts = name.split(separator: " ").prefix(2)
        return parts.compactMap { $0.first }.map(String.init).joined().uppercased()
    }

    /// 총 잠수 시간 — 시스템 단위 포맷(로케일·복수형 포함, 예: '12시간 34분', '12 hr, 34 min').
    static func bottomTime(_ seconds: TimeInterval, locale: Locale = .current) -> String {
        let total = max(0, Int(seconds.isFinite ? seconds : 0))
        let minutes = (total + 30) / 60
        var style = Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes], width: .abbreviated)
        style.locale = locale
        return Duration.seconds(minutes * 60).formatted(style)
    }

    /// STA 정지 시간 — m:ss.
    static func hold(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - Share preferences (local)

/// 공유 이미지 설정 — 이 기기 전용 선호(UserDefaults). 오너 결정 2026-09-27 §10: 자격증 번호는 공유 이미지에
/// **기본으로 빠진다**. 사용자가 켜면 들어가고, 마지막 선택을 기억한다(개인정보 기본 최소 노출).
/// 계정 삭제가 `allKeys`를 지운다(AuthManager). 선호일 뿐 사용자 자료가 아니라 '빈 저장소' 판정에는 넣지 않는다.
nonisolated enum DiverCardSharePreferences {
    static let includeCertNumberKey = "diverCard.share.includeCertNumber.v1"
    /// 기본값 — 꺼짐. 바꾸면 결정 위반이다(DiverCardShareTests가 고정).
    static let includeCertNumberDefault = false
    static var allKeys: [String] { [includeCertNumberKey] }

    static func includeCertNumber(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: includeCertNumberKey) as? Bool ?? includeCertNumberDefault
    }

    static func setIncludeCertNumber(_ value: Bool, defaults: UserDefaults = .standard) {
        defaults.set(value, forKey: includeCertNumberKey)
    }

    /// 공유 이미지의 카드에 찍을 번호 — 꺼져 있거나 번호가 없으면 nil(칸 자체를 그리지 않는다).
    static func sharedCertNumber(_ raw: String, include: Bool) -> String? {
        guard include else { return nil }
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)   // DiverCardText.certNumber와 같은 규칙
        return t.isEmpty ? nil : t
    }

    /// 공유 시트가 '카드 사진에는 번호가 보일 수 있다'고 알려야 하는가(리뷰 2026-09-27).
    /// 번호 스위치는 카드 **면**의 번호 칸만 뺀다 — 실물 자격증 사진에는 번호가 인쇄돼 있어, 사진을 넣으면 번호도 함께 나간다.
    /// 사진 스위치가 켜져 있고, 넣을 카드 사진(앞/뒤 — 프로필 사진은 아니다)이 있고, 번호를 넣기로 하지 않았을 때(스위치 꺼짐,
    /// 또는 프로필에 번호가 없어 스위치가 없음) 알린다. 번호를 켠 사람은 이미 번호를 보이기로 했다.
    static func cardPhotosMayShowCertNumber(includePhotos: Bool, hasCardPhotos: Bool, includesCertNumber: Bool) -> Bool {
        includePhotos && hasCardPhotos && !includesCertNumber
    }
}

// MARK: - Certification date (calendar day, not a moment)

/// 자격증 취득일은 **달력 날짜**다 — 순간(Date)이 아니다. 종전에는 편집기를 연 시각의 시·분이 붙은 순간을 그대로 저장하고
/// 현재 시간대로 찍어서, 서울에서 고른 '2019년 6월 15일 10:00'이 호놀룰루·칸쿤에서는 '6월 14일'로 보였다 — 해외 다이브숍이
/// 카드를 보는 바로 그때다(2.2 lane F 리뷰 F1).
/// 규칙: 저장값 = 고른 날의 (그레고리력) 연·월·일 **12:00 UTC**. 표시는 UTC로 찍는다. 편집기에 넣을 때는 그 연·월·일의
/// 현지 자정으로 되돌린다 — 그래서 어느 시간대에서 열고 닫아도 저장값이 움직이지 않는다(UTC+14에서도).
/// 12:00인 이유: UTC 자정이면 표시 쪽 계산이 조금만 어긋나도 전날로 넘어간다. 정오는 양쪽으로 12시간 여유가 있다.
nonisolated enum DiverCertDate {
    static let storageTimeZone = TimeZone(secondsFromGMT: 0)!

    private static func gregorian(_ timeZone: TimeZone) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        return cal
    }

    /// 편집기에서 고른 값(현지 시간대의 어떤 순간) → 그 현지 날짜의 12:00 UTC.
    static func storedValue(fromPicked picked: Date, in timeZone: TimeZone = .current) -> Date {
        let ymd = gregorian(timeZone).dateComponents([.year, .month, .day], from: picked)
        var noon = DateComponents()
        noon.year = ymd.year; noon.month = ymd.month; noon.day = ymd.day; noon.hour = 12
        return gregorian(storageTimeZone).date(from: noon) ?? picked
    }

    /// 저장값 → 편집기에 넣을 현지 날짜(그 연·월·일의 현지 자정). 자정인 이유: 오늘을 고른 경우에도 `...Date()` 범위 안이다.
    static func pickerValue(fromStored stored: Date, in timeZone: TimeZone = .current) -> Date {
        let ymd = gregorian(storageTimeZone).dateComponents([.year, .month, .day], from: stored)
        let local = gregorian(timeZone)
        var day = DateComponents()
        day.year = ymd.year; day.month = ymd.month; day.day = ymd.day
        guard let date = local.date(from: day) else { return stored }
        return local.startOfDay(for: date)
    }

    /// 표시 형식 — 로케일의 날짜, 시간대는 저장 기준(UTC) 고정. 현재 시간대를 쓰면 날짜가 하루 움직인다.
    static func formatStyle(locale: Locale = .current) -> Date.FormatStyle {
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale)
        style.timeZone = storageTimeZone
        return style
    }

    static func format(_ stored: Date, locale: Locale = .current) -> String {
        stored.formatted(formatStyle(locale: locale))
    }
}

// MARK: - Card photos (local files, included in device backup)

nonisolated enum DiverCardPhotoSide: String, CaseIterable, Identifiable {
    case front, back
    var id: String { rawValue }
    var labelKey: String { self == .front ? "diver_card.photo_front" : "diver_card.photo_back" }
}

nonisolated enum DiverCardPhotoStore {
    static let directoryName = "DiverCard"
    /// 저장 상한(긴 변, px) — 카드 글자(자격증 번호 ≈ 2 mm)를 읽기에 충분하고 원본(12–48 MP)을 두지 않는다.
    /// 2.2 wave1: 1800 → 1600(오너 결정 §10 '앱 목적에 맞는 크기'). 초판으로 저장된 사진은 시작 시 정비가 한 번 다시 줄인다.
    static let maxPixelLength: CGFloat = 1600
    /// JPEG 품질 — 초판 0.85 → 0.8.
    static let jpegQuality: CGFloat = 0.8
    /// 용량 목표 — 첫 인코딩이 넘으면 품질을 0.1씩 낮춘다(`minimumJPEGQuality`까지). 목표일 뿐 한계는 아니다:
    /// 가장 낮은 품질에서도 넘으면 그 결과를 저장한다(사진을 버리지 않는다).
    static let targetMaxBytes = 600_000
    static let minimumJPEGQuality: CGFloat = 0.5

    /// 품질 계단 — 순수(인코더를 받는다). 0.8 → 0.7 → 0.6 → 0.5, 목표 이하가 나오면 멈춘다. 인코딩 실패는 그때까지의 최선(없으면 nil).
    static func encodeWithinTarget(maxBytes: Int = targetMaxBytes, start: CGFloat = jpegQuality,
                                   floor: CGFloat = minimumJPEGQuality, encode: (CGFloat) -> Data?) -> Data? {
        var quality = start
        var best: Data? = nil
        while true {
            guard let data = encode(quality) else { return best }
            best = data
            let next = quality - 0.1
            if data.count <= maxBytes || next < floor - 0.0001 { return data }
            quality = next
        }
    }

    /// 기본 위치: Application Support/DiverCard. 테스트는 임시 디렉터리를 넘긴다.
    static func directory(base: URL? = nil) -> URL {
        let root = base ?? (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                            ?? FileManager.default.temporaryDirectory)
        return root.appendingPathComponent(directoryName, isDirectory: true)
    }

    static func url(for side: DiverCardPhotoSide, base: URL? = nil) -> URL {
        directory(base: base).appendingPathComponent("\(side.rawValue).jpg")
    }

    /// 저장 — 기기 백업에 **포함**, 완전 파일 보호. 실패하면 throw(화면이 알린다 — 조용히 버리지 않는다).
    /// 2.2 TestFlight 빌드는 폴더와 파일에 백업 제외 표시를 달았다 — 저장할 때마다 그 표시를 지운다(`includeInBackup`).
    /// 표시를 지우지 못해도 사진은 남긴다: 그 실패의 결과는 '이번 백업에서 빠진다'뿐이고, 방금 고른 사진을 지우는 쪽이 더 나쁘다
    /// (종전에는 반대 방향 — 제외 표시에 실패하면 파일을 지웠다. 제외가 목적이던 때의 규칙이다). 시작 시 정비가 다시 시도한다.
    static func save(_ jpegData: Data, side: DiverCardPhotoSide, base: URL? = nil) throws {
        writeLock.lock()
        defer { writeLock.unlock() }
        try unlockedSave(jpegData, side: side, base: base)
    }

    /// `writeLock`을 쥔 채로만 부른다.
    private static func unlockedSave(_ jpegData: Data, side: DiverCardPhotoSide, base: URL?) throws {
        let dir = directory(base: base)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileURL = url(for: side, base: base)
        #if os(iOS)
        try jpegData.write(to: fileURL, options: [.atomic, .completeFileProtection])
        #else
        try jpegData.write(to: fileURL, options: [.atomic])
        #endif
        includeInBackup(dir)
        includeInBackup(fileURL)
    }

    /// 백업 제외 표시가 있으면 지운다(없으면 아무것도 하지 않는다). 폴더에 표시가 남으면 그 안의 파일도 백업에서 빠진다.
    /// 실패는 삼킨다 — 위 `save` 주석.
    static func includeInBackup(_ url: URL) {
        var target = url
        target.removeAllCachedResourceValues()   // 교체·다른 URL 인스턴스의 쓰기 뒤에도 실제 값을 읽는다
        guard (try? target.resourceValues(forKeys: [.isExcludedFromBackupKey]))?.isExcludedFromBackup == true else { return }
        var values = URLResourceValues()
        values.isExcludedFromBackup = false
        try? target.setResourceValues(values)
    }

    static func load(_ side: DiverCardPhotoSide, base: URL? = nil) -> Data? {
        try? Data(contentsOf: url(for: side, base: base))
    }

    /// 그 면에 사진 파일이 있는가 — 읽을 수 있는지와는 별개다. 완전 파일 보호라 기기가 잠긴 동안 `load`는 nil이지만 사진은 있다
    /// (2.2 cloudon 리뷰: iCloud 동기화가 '읽지 못함'을 '지웠음'으로 읽고 방금 올린 사본을 지우면 안 된다).
    static func exists(_ side: DiverCardPhotoSide, base: URL? = nil) -> Bool {
        FileManager.default.fileExists(atPath: url(for: side, base: base).path)
    }

    /// 쓰기 직렬화 — 화면의 저장·삭제, 계정 삭제, 시작 시 정비(재압축), iCloud 복원이 서로 다른 태스크에서 같은 파일을 만진다.
    /// 한 번에 하나만: 정비가 옛 사진을 읽는 사이 사용자가 새 사진을 저장했다면, 정비가 그 위에 옛 사진의 축소본을 덮어쓰면 안 된다.
    static let writeLock = NSLock()

    /// 그 면에 사진이 **없을 때만** 저장한다(iCloud 복원 — 로컬 사진을 덮어쓰지 않는다). 저장했으면 true.
    @discardableResult
    static func saveIfMissing(_ jpegData: Data, side: DiverCardPhotoSide, base: URL? = nil) throws -> Bool {
        writeLock.lock()
        defer { writeLock.unlock() }
        guard !FileManager.default.fileExists(atPath: url(for: side, base: base).path) else { return false }
        try unlockedSave(jpegData, side: side, base: base)
        return true
    }

    /// 한 장 삭제. 실패하면 throw — 화면은 성공했을 때만 사진을 지운다(리뷰 F3: `try?`였을 때는 화면에서만 사라지고
    /// 신분 문서 이미지가 디스크에 남아 다음 reload()에 되살아났다). 없는 파일은 성공.
    static func delete(_ side: DiverCardPhotoSide, base: URL? = nil) throws {
        writeLock.lock()
        defer { writeLock.unlock() }
        let fileURL = url(for: side, base: base)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        try FileManager.default.removeItem(at: fileURL)
    }

    static func hasAnyPhoto(base: URL? = nil) -> Bool {
        DiverCardPhotoSide.allCases.contains { FileManager.default.fileExists(atPath: url(for: $0, base: base).path) }
    }

    /// 계정 삭제 — 폴더째. 실패는 throw(AuthManager가 로컬 정리 실패로 다룰 수 있게).
    static func deleteAll(base: URL? = nil) throws {
        writeLock.lock()
        defer { writeLock.unlock() }
        let dir = directory(base: base)
        if FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.removeItem(at: dir)
        }
    }

    #if canImport(UIKit)
    /// 긴 변을 `maxPixelLength` 이하로 줄여 JPEG로(품질 계단 `encodeWithinTarget`). 원본이 이미 작으면 크기는 그대로(재압축만).
    static func preparedJPEG(from image: UIImage, maxPixelLength: CGFloat = maxPixelLength) -> Data? {
        let pixelW = image.size.width * image.scale
        let pixelH = image.size.height * image.scale
        let longest = max(pixelW, pixelH)
        guard longest > 0 else { return nil }
        let ratio = min(1, maxPixelLength / longest)
        let target = CGSize(width: (pixelW * ratio).rounded(), height: (pixelH * ratio).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let rendered = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return encodeWithinTarget { rendered.jpegData(compressionQuality: $0) }
    }
    #endif

    // MARK: Maintenance (2.2 wave1 migration)

    /// 긴 변(px) — 디코드하지 않고 이미지 속성만 읽는다. 이미지가 아니면 nil.
    static func pixelLongestSide(of data: Data) -> CGFloat? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width > 0, height > 0 else { return nil }
        return CGFloat(max(width, height))
    }

    #if canImport(UIKit)
    /// 저장된 사진 하나를 다시 줄인다 — ImageIO 썸네일(EXIF 방향 반영, 긴 변 `maxPixelLength`) → 품질 계단. 실패하면 nil.
    static func recompressedJPEG(from data: Data, maxPixelLength: CGFloat = maxPixelLength) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxPixelLength),
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = UIImage(cgImage: cgImage)
        return encodeWithinTarget { image.jpegData(compressionQuality: $0) }
    }

    /// 사진 정비 — 오너 결정 2026-09-27 §10을 이미 저장된 사진에 적용한다. 멱등(한 번 끝나면 다시 할 일이 없다):
    ///  1) 초판(2.2 TestFlight)이 폴더·파일에 단 백업 제외 표시를 지운다 — 새 iPhone에서도 사진이 남게.
    ///  2) 긴 변이 `maxPixelLength`보다 큰 사진(초판 1800 px)을 다시 줄인다. 새 파일을 같은 폴더의 임시 파일로 **먼저** 쓰고,
    ///     다시 읽어 확인한 뒤 `replaceItemAt`으로 바꾼다 — 새 파일이 생기기 전에는 원본을 지우지 않는다.
    ///     읽기 실패(잠금 중 — 완전 파일 보호)·디코드 실패·쓰기 실패·교체 실패는 원본을 그대로 두고 다음 실행으로 넘긴다.
    ///  재압축 여부는 **픽셀 크기로만** 정한다 — 용량으로 정하면 목표 아래로 내려가지 않는 사진을 실행할 때마다 다시 압축해
    ///  화질이 계속 떨어진다. 한 번 줄인 사진은 긴 변이 상한 이하라 다시 건드리지 않는다.
    /// 화면의 저장·삭제와 겹치지 않게 `writeLock` 아래에서 돈다. 돌려주는 값: 다시 줄인 면(테스트·로그용).
    @discardableResult
    static func maintainStoredPhotos(base: URL? = nil) -> [DiverCardPhotoSide] {
        writeLock.lock()
        defer { writeLock.unlock() }
        let dir = directory(base: base)
        guard FileManager.default.fileExists(atPath: dir.path) else { return [] }
        includeInBackup(dir)
        var recompressed: [DiverCardPhotoSide] = []
        for side in DiverCardPhotoSide.allCases {
            let fileURL = url(for: side, base: base)
            guard FileManager.default.fileExists(atPath: fileURL.path) else { continue }
            includeInBackup(fileURL)
            guard let data = try? Data(contentsOf: fileURL),
                  let longest = pixelLongestSide(of: data), longest > maxPixelLength + 0.5 else { continue }
            if replaceWithRecompressed(data, at: fileURL, in: dir) { recompressed.append(side) }
        }
        return recompressed
    }

    /// 새 파일 먼저 → 확인 → 교체. 어느 단계든 실패하면 임시 파일만 지우고 원본은 그대로 둔다(false).
    private static func replaceWithRecompressed(_ data: Data, at fileURL: URL, in dir: URL) -> Bool {
        guard let smaller = recompressedJPEG(from: data) else { return false }
        let temp = dir.appendingPathComponent(".\(fileURL.lastPathComponent).recompress.tmp")
        // 교체에 성공하면 임시 파일은 이미 옮겨져 없다 — 이 정리는 실패 경로용이다.
        defer { try? FileManager.default.removeItem(at: temp) }
        do {
            try? FileManager.default.removeItem(at: temp)
            #if os(iOS)
            try smaller.write(to: temp, options: [.completeFileProtection])
            #else
            try smaller.write(to: temp)
            #endif
            guard let written = try? Data(contentsOf: temp), written == smaller,
                  let side = pixelLongestSide(of: written), side <= maxPixelLength + 0.5 else { return false }
            _ = try FileManager.default.replaceItemAt(fileURL, withItemAt: temp)
        } catch {
            return false
        }
        includeInBackup(fileURL)
        return true
    }
    #endif

    /// 앱 시작 시 한 번(RootView.onAppear) — 메인 밖에서(재압축은 디코드·인코딩이다). 카드 화면을 열지 않는 사용자의 사진도
    /// 백업 제외 표시가 지워진다.
    static func scheduleMaintenance() {
        #if canImport(UIKit)
        Task.detached(priority: .utility) { maintainStoredPhotos() }
        #endif
    }
}
