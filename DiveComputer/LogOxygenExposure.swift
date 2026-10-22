//
//  LogOxygenExposure.swift
//  DiveComputer
//
//  v2.2 (lane B): 스쿠버 로그 상세의 산소 노출(CNS%·OTU) — 어떤 값을 보여 줄지의 판정과 그 행.
//
//  값의 출처는 둘이고, 화면이 둘을 구분한다:
//   · 기록값(recorded) — 워치가 다이브 중 ppO₂ 알람과 같은 ppO₂로 적산해 WatchConnectivity로 보낸 종료 CNS(잔류 포함)와
//     이번 다이브 OTU(DiveLog.cnsPercent / .otu). 로컬 저장과 워치 페이로드에 살고, CloudKit 매핑은 OxygenExposureCloudSync다
//     (2.2 cloudon — 2026-09-28 배포로 열림). 출처 표지 "recorded"가 붙은 값만 기록값으로 돌아온다.
//   · 계산값(calculated) — 기록이 없는 로그(2.2 이전 워치, 게이트가 닫힌 동안 iCloud에서 복원한 로그)는 routeSamples(1 Hz 수심)와 탱크 O₂
//     비율로 같은 모델(OxygenToxicity, 워치 미러)을 다시 돌린다. 이전 다이브의 잔류 CNS는 알 수 없으므로 빠진다 —
//     '계산값' 태그와 각주가 그 사실을 말한다.
//  프리다이브 로그는 대상이 아니다(nil). 프로파일도 기록도 없으면 nil → 행은 '—'.
//

import SwiftUI

// v2.2 (io): nonisolated — 내보내기(CSV·UDDF)가 메인 밖(Task.detached)에서 같은 판정을 쓴다. 값 타입과 순수 계산뿐이다.
nonisolated enum LogOxygenExposure {

    enum Source: Equatable { case recorded, calculated }

    struct Resolved: Equatable {
        let cnsPercent: Double
        let otu: Double
        let source: Source
        /// v2.2 (cns 레인, 오너 결정 2026-09-27 §3): ppO₂가 CNS 모델 범위(1.6 bar)를 넘었다 — 그 구간 CNS는 1.6 bar 줄의 속도로만
        ///   셌으므로 CNS가 하한이다. 기록값은 워치 표시(o2ModelRangeExceeded), 계산값은 프로파일에서 다시 판정한다.
        var modelRangeExceeded: Bool = false
    }

    /// 워치 ppO₂ 알람과 같은 식 — `DecoEngine.computePPO2`(주위압 1 + 수심/10 bar × fO₂)와
    ///   `DiveCoreEngine.alarmFO2`(O₂ 21~40 % 클램프)의 미러. LogOxygenExposureTests가 워치 소스와 대조한다.
    static func ppO2(depthMeters: Double, oxygenPercent: Int) -> Double {
        let fO2 = Double(min(max(oxygenPercent, 21), 40)) / 100.0
        let depth = depthMeters.isFinite ? max(0, depthMeters) : 0
        return (1.0 + depth / 10.0) * fO2
    }

    static func resolve(_ log: DiveLog) -> Resolved? {
        if log.diveMode == .freedive { return nil }   // v2.2 (io): nonisolated — isFreedive(= self == .freedive)와 같은 판정
        if let cns = log.cnsPercent, let otu = log.otu, cns.isFinite, otu.isFinite, cns >= 0, otu >= 0 {
            return Resolved(cnsPercent: cns, otu: otu, source: .recorded,
                            modelRangeExceeded: log.o2ModelRangeExceeded ?? false)
        }
        guard let samples = log.routeSamples, samples.count >= 2 else { return nil }
        // 혼합 기체를 기록하지 않은 워치 레코드는 기본 TankConfig(공기 21 %)로 온다(DiveLogStore.makeDiveLog) — 폰은 그 둘을
        //   구분할 수 없다. 나이트록스 다이브라면 과소 계산이므로 각주(log.o2.calculated_note)가 '기록이 없으면 공기'라고 말한다.
        let o2 = log.tankConfig.oxygenPercent
        let profile = samples.map {
            OxygenToxicity.ProfilePoint(seconds: Double($0.t), ppO2: ppO2(depthMeters: $0.depth, oxygenPercent: o2))
        }
        let exposure = OxygenToxicity.exposure(profile: profile)
        return Resolved(cnsPercent: exposure.cnsPercent, otu: exposure.otu, source: .calculated,
                        modelRangeExceeded: exposure.exceededModelRange || (log.o2ModelRangeExceeded ?? false))
    }

    /// CNS % — 로케일 백분율 형식("23%", "23 %", "%23"), 정수 **내림**(워치 계기 표시와 같은 규칙 — 80 % 주의 임계와 숫자가 어긋나지 않게).
    static func percentText(_ cnsPercent: Double, locale: Locale = .current) -> String {
        let f = NumberFormatter()
        f.locale = locale
        f.numberStyle = .percent
        f.multiplier = 1   // 값이 이미 % 단위다 — /100 후 ×100 왕복의 부동소수 오차(29 → 28.999…)가 내림에서 1 %p를 깎지 않게
        f.maximumFractionDigits = 0
        f.roundingMode = .floor
        return f.string(from: NSNumber(value: max(0, cnsPercent))) ?? "\(Int(max(0, cnsPercent).rounded(.down)))%"
    }

    /// OTU — 로케일 정수 형식(내림 — 워치와 같은 규칙).
    static func otuText(_ otu: Double, locale: Locale = .current) -> String {
        let f = NumberFormatter()
        f.locale = locale
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        f.roundingMode = .floor
        return f.string(from: NSNumber(value: max(0, otu))) ?? "\(Int(max(0, otu).rounded(.down)))"
    }

    static func noteKey(for source: Source) -> String {
        source == .calculated ? "log.o2.calculated_note" : "log.o2.recorded_note"
    }
}

/// 로그 상세 '안전' 카드의 CNS·OTU 두 행 + 출처 각주. 카드 배경·테두리는 호출부 카드가 그린다.
struct LogOxygenExposureRows: View {
    let log: DiveLog

    var body: some View {
        let resolved = LogOxygenExposure.resolve(log)
        let calculated = resolved?.source == .calculated
        VStack(spacing: 0) {
            LogOxygenExposureRow(title: "log.o2.cns_end".localized,
                                 value: resolved.map { LogOxygenExposure.percentText($0.cnsPercent) } ?? "—",
                                 calculatedTag: calculated)
            Rectangle()
                .fill(DiveColors.iphoneDivider)
                .frame(height: 0.5)
                .padding(.leading, DiveSpacing.lg)
            LogOxygenExposureRow(title: "log.o2.otu".localized,
                                 value: resolved.map { LogOxygenExposure.otuText($0.otu) } ?? "—",
                                 calculatedTag: calculated)
            if let resolved, resolved.modelRangeExceeded {
                // v2.2 (cns 레인, 오너 결정 §3): 모델 범위 초과 — CNS가 하한이라는 사실을 숫자 바로 아래에서 밝힌다.
                Label("log.o2.model_range_exceeded".localized, systemImage: "exclamationmark.triangle")
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DiveSpacing.lg)
                    .padding(.bottom, DiveSpacing.sm)
            }
            if let resolved {
                Text(LogOxygenExposure.noteKey(for: resolved.source).localized)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DiveSpacing.lg)
                    .padding(.bottom, DiveSpacing.md)
            }
        }
    }
}

/// DetailRow와 같은 모양의 행 — 추정 태그 자리에 '계산값' 태그를 단다. 태그와 VoiceOver 라벨은 같은 Bool에서 나온다.
struct LogOxygenExposureRow: View {
    let title: String
    let value: String
    var calculatedTag: Bool = false

    var body: some View {
        HStack {
            Text(title)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelPrimary)
            if calculatedTag {
                Text("log.o2.calculated_tag".localized)
                    .font(DiveTypography.Phone.microLabel)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .padding(.horizontal, DiveSpacing.xs + DiveSpacing.xxs)
                    .padding(.vertical, DiveSpacing.xxs)
                    .background(Capsule().fill(DiveColors.iphoneMuted))
            }
            Spacer()
            Text(value)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .monospacedDigit()
        }
        .padding(DiveSpacing.lg)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(calculatedTag ? "\(title), \("log.o2.calculated_tag".localized)" : title))
        .accessibilityValue(Text(value))
    }
}
