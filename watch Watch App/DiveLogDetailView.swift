import SwiftUI

// v1.2: 로그 표시 단위 변환 헬퍼 (사용자 설정 반영). 파일 스코프 private.
private func logDepthVal(_ m: Double) -> String {
    let st = WatchSettingsManager.shared.settings
    // v1.1.7 (2026-09 구조 정리): String(format:)은 C 로케일이라 소수 구분자가 항상 마침표였다.
    //   같은 다이브를 다이브 중 히어로·로그북 목록은 "18,5"(로케일)로, 이 상세는 "18.5"로 보여줬다.
    //   UnitConversion.decimal(NumberFormatter)로 통일 — 워치 전 화면이 같은 구분자를 쓴다.
    return st.depthUnit == .feet
        ? UnitConversion.decimal(UnitConversion.depthInFeet(fromMeters: m), fractionDigits: 0)
        : UnitConversion.decimal(m, fractionDigits: 1)
}
private func logDepthSym() -> String { WatchSettingsManager.shared.settings.depthUnit.symbol }
/// 상세 화면의 수온 표기. **없는 값은 없다고 적는다.**
///
/// v2.0 (2026-09, 전체 감사 2라운드): -99는 '수온 샘플이 없었다'는 센티넬인데(makeDiveLog가 nil로 바꾼다)
///   이 화면만 그대로 포맷해 `-99°C` / `-146°F`를 찍었다. **같은 로그의 목록 화면(WatchLogbookView)은
///   이미 v2.0에서 같은 가드를 넣어 숨기고 있었다** — 한 로그를 목록에서는 정상으로, 상세에서는
///   영하 99도로 보여주는 상태였다. 수심 센서를 안 쓰는 STA/DYN 세션은 센서 수온이 신선할 때만
///   값이 있어 이 상태가 흔하고, 크래시 복구 로그도 마찬가지다.
///   다이버가 자기 로그에서 영하 99도를 보는 것은 데이터 전체가 틀렸다는 신호로 읽힌다.
private func logFmtTemp(_ c: Double) -> String? {
    guard c > -50 else { return nil }
    let st = WatchSettingsManager.shared.settings
    return st.temperatureUnit == .fahrenheit ? String(format: "%.0f\u{00B0}F", UnitConversion.celsiusToFahrenheit(c)) : String(format: "%.0f\u{00B0}C", c)
}
private func logFmtAscent(_ mpm: Double, known: Bool) -> String {
    // v2.0 (감사): %.1f는 C 로케일 고정 — 같은 화면의 수심은 이미 "18,5 m"인데 상승속도만 "9.2 m/min"이었다.
    // v2.1 (2026-09-22, 전체 점검): 피트도 소수 1자리('29.5 ft/min')였다 — 같은 화면의 수심은 '59 ft'(정수).
    //   피트는 정수로. 샘플 없이 저장된 로그(크래시 복구)는 '—'. 규칙은 DiveLogRecordText.ascentText 한 곳.
    DiveLogRecordText.ascentText(metersPerMinute: mpm,
                                 unit: WatchSettingsManager.shared.settings.depthUnit,
                                 known: known)
}

/// v2.1 (2026-09-22, 전체 점검): 로그 상세 3페이지의 구성 규칙 — 순수 함수라 테스트가 표로 고정한다.
enum DiveLogDetailPages {
    /// 통계 카드에 행이 있는가: 심박 샘플(평균·최대 심박) 또는 스쿠버(최대 상승·최저 NDL).
    ///   프리다이브 세션은 두 저장 지점 모두 `heartRateSamples: []`라 항상 거짓이다.
    static func extraStatsHasRows(isFreedive: Bool, heartRateSampleCount: Int) -> Bool {
        heartRateSampleCount > 0 || !isFreedive
    }

    /// 3페이지를 만들 것인가: 통계 행이나 입수 GPS 지도 중 하나라도 있을 때.
    static func showsExtraPage(isFreedive: Bool, heartRateSampleCount: Int, hasLocation: Bool) -> Bool {
        extraStatsHasRows(isFreedive: isFreedive, heartRateSampleCount: heartRateSampleCount) || hasLocation
    }
}


#if os(watchOS)

// MARK: - Dive Log Detail View (3 Crown Pages)

struct DiveLogDetailView: View {
    let dive: DiveLogRecord

    @State private var selectedPage = 0

    /// 2.3 Datum (§1.1): 플래그가 켜지면 보드 블루 #4BA3EC, 꺼지면 종전 브랜드 시안.
    private var brandCyan: Color { DatumWatchPalette.accent(legacy: Color(red: 0.20, green: 0.77, blue: 0.82)) }

    // MARK: - 프리다이브 세션 컨텍스트
    //
    // v1.1.7 (2026-09, 출시 감사): 이 화면은 모든 로그를 스쿠버로 그렸다. STA/DYN/DNF 세션은
    //   수심 센서를 쓰지 않아 maxDepth·avgDepth·maxAscentRate가 전부 0인데, 히어로에 "0.0 m",
    //   통계에 "평균 수심 0.0 m", "최대 상승 0.0 m/min"을 실측처럼 찍었다. 정작 세션의 내용인
    //   서브잠수(횟수·최고 기록·수면 휴식)와 종목 태그는 어디에도 없었다 — 같은 로그의
    //   아이폰 상세는 v2.0부터 전부 보여준다. 워치도 기록된 것만, 기록된 대로 보여준다.
    private var isFreedive: Bool { (DiveMode(rawValue: dive.diveMode) ?? .scuba) == .freedive }
    private var freediveTag: String { dive.freediveDiscipline ?? "" }
    private var freediveSubs: [FreediveSubDive] {
        (dive.freediveSubDives ?? []).sorted { $0.index < $1.index }
    }
    private var freediveIsDynamic: Bool { freediveTag == "DYN" || freediveTag == "DNF" }
    /// 수심이 이 종목의 값인가. STA/DYN/DNF는 아니다 — 태그 없는 구 로그는 데이터로 폴백한다.
    private var freediveUsesDepth: Bool { dive.freediveUsesDepth }
    /// 기록 당시 풀 단위로 되돌린 거리 문자열 — 저장은 항상 m지만 다이버가 센 숫자는 랩 × 풀 길이다.
    private func poolDistanceText(_ sub: FreediveSubDive) -> String? {
        guard let meters = sub.distance, meters > 0.5 else { return nil }
        let yards = sub.poolIsYards ?? false
        let value = yards ? meters / 0.9144 : meters
        return "\(UnitConversion.decimal(value, fractionDigits: 0)) \(yards ? "yd" : "m")"
    }
    /// 수심을 쓰지 않는 종목의 히어로 값 — DYN/DNF는 최장 거리, STA는 최장 호흡정지.
    private var freediveHeroValue: (value: String, caption: String)? {
        let subs = freediveSubs
        if freediveIsDynamic {
            let best = subs.max { ($0.distance ?? 0) < ($1.distance ?? 0) }
            if let best, let text = poolDistanceText(best) {
                return (text, "freedive.stat.longest".localized)
            }
            return nil
        }
        guard let longest = subs.map(\.duration).max(), longest > 0 else { return nil }
        return (FreediveFormat.clock(longest, padMinutes: true), "freedive.metric.hold".localized)
    }

    /// v2.1 (2026-09-22, 전체 점검): 3페이지 통계 카드에 그릴 행이 있는가.
    private var extraStatsHasRows: Bool {
        DiveLogDetailPages.extraStatsHasRows(isFreedive: isFreedive,
                                             heartRateSampleCount: dive.heartRateSamples.count)
    }

    var body: some View {
        TabView(selection: $selectedPage) {
            // Page 1: Basic Info
            diveInfoPage
                .tag(0)

            // Page 2: Depth Graph
            depthGraphPage
                .tag(1)

            // Page 3: Extra Info + Map
            // v2.1 (2026-09-22, 전체 점검): 프리다이브 세션은 두 저장 지점 모두 `heartRateSamples: []`라 통계 카드의
            //   세 분기가 전부 거짓이었다 — 빈 VStack에 패딩·배경만 남아 크라운 한 페이지 전체가 20pt 회색 점 하나였다.
            //   보여줄 것(통계 행 또는 입수 GPS 지도)이 있을 때만 페이지를 만든다.
            if DiveLogDetailPages.showsExtraPage(isFreedive: isFreedive,
                                                 heartRateSampleCount: dive.heartRateSamples.count,
                                                 hasLocation: dive.hasLocation) {
                extraInfoPage
                    .tag(2)
            }
        }
        .tabViewStyle(.verticalPage)
        .navigationTitle(String(format: "logbook.dive_number".localized, dive.diveNumber))
    }

    // MARK: - Page 1: Dive Info

    private var diveInfoPage: some View {
        ScrollView {
            VStack(spacing: 8) {
                // Header card
                diveHeaderCard

                // Stats grid
                statsCard
            }
            .padding(.horizontal, 6)
        }
    }

    private var diveHeaderCard: some View {
        let cardBg = DiveColors.surfaceCard

        return VStack(alignment: .leading, spacing: 6) {
            // Mode badge + date
            HStack(spacing: 6) {
                modeBadge
                Spacer()
                Text(dive.relativeDateString)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundColor(DiveColors.labelSecondary)
            }

            // Max Depth (hero) — 수심을 쓰지 않는 종목은 그 종목의 값을 대신 세운다.
            if freediveUsesDepth {
                HStack(alignment: .lastTextBaseline, spacing: 3) {
                    Text(logDepthVal(dive.maxDepth))
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .monospacedDigit()
                    Text(logDepthSym())
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .foregroundColor(DiveColors.labelSecondary)
                }
            } else if let hero = freediveHeroValue {
                VStack(alignment: .leading, spacing: 0) {
                    Text(hero.value)
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(hero.caption)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundColor(DiveColors.labelSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }

            // Duration
            HStack(spacing: 4) {
                Image(systemName: "clock")
                    .font(.system(size: 10))
                    .foregroundColor(brandCyan)
                Text(dive.durationFormatted)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .monospacedDigit()
            }

            if let location = dive.locationName {
                HStack(spacing: 4) {
                    Image(systemName: "mappin")
                        .font(.system(size: 10))
                        .foregroundColor(brandCyan)
                    Text(location)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundColor(brandCyan)
                        .lineLimit(1)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(cardBg)
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(Color(white: 0.15), lineWidth: 1)
                )
        )
    }

    private var statsCard: some View {
        let cardBg = DiveColors.surfaceCard

        return VStack(spacing: 6) {
            // v2.0.1 (감사 3라운드): 평균 수심은 **프리다이브 전체**에서 기록되지 않는다 —
            //   저장부가 종목과 무관하게 `avgDepth: 0`을 쓴다(DiveMainView:1656, :1745).
            //   종전 게이트(freediveUsesDepth)는 CWT/FIM을 통과시켜 '평균 수심 0.0m'를 실측처럼 찍었다.
            //   같은 화면의 최대수심은 실측이라 한 카드 안에서 서로를 부정했다.
            if !isFreedive {
                detailRow(icon: "chart.line.downtrend.xyaxis", label: "log.avg_depth".localized,
                          value: logDepthVal(dive.avgDepth) + logDepthSym(), color: brandCyan)
            }

            // v2.0 (감사): 수온 샘플이 없으면 행 자체를 그리지 않는다(목록 화면과 같은 규칙).
            if let tempText = logFmtTemp(dive.temperature) {
                detailRow(icon: "thermometer", label: "general.temperature".localized,
                          value: tempText, color: DiveColors.temperature)
            }

            detailRow(icon: "water.waves", label: "settings.dive_mode".localized,
                      value: (DiveMode(rawValue: dive.diveMode) ?? .scuba).localizedName, color: brandCyan)

            // 종목 태그(CWT/CWTB/FIM/STA/DYN/DNF) — 로그에 기록된 값, 휴리스틱 아님.
            if isFreedive, !freediveTag.isEmpty {
                detailRow(icon: "figure.water.fitness", label: "freedive.discipline.title".localized,
                          value: freediveTag, color: DiveMode.freedive.primaryColor)
            }
            // 세션의 실제 내용 — 잠수 횟수와 수면 휴식 총합.
            if isFreedive, !freediveSubs.isEmpty {
                detailRow(icon: "repeat", label: "freedive.stat.reps".localized,
                          value: "\(freediveSubs.count)", color: DiveMode.freedive.primaryColor)
                let rest = freediveSubs.map(\.surfaceIntervalBefore).reduce(0, +)
                if rest > 0 {
                    detailRow(icon: "pause.circle", label: "freedive.rest.surface".localized,
                              value: FreediveFormat.clock(rest, padMinutes: true), color: Color(white: 0.7))
                }
            }

            // v2.1 (2026-09-22, 전체 점검): 라벨이 런처 Start 버튼의 동사(common.start — Iniciar/Démarrer/Başlat)라
            //   'Démarrer 17:05'처럼 버튼으로 읽혔다. 시작 '시각' 전용 키.
            detailRow(icon: "clock", label: "log.start_time".localized,
                      value: dive.timeString, color: Color(white: 0.7))
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(cardBg)
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(Color(white: 0.15), lineWidth: 1)
                )
        )
    }

    // MARK: - Page 2: Depth Graph

    /// v2.1 (2026-09-22, 전체 점검): 서브잠수 목록 폴백은 **프리다이브 세션에만** 적용한다. 스쿠버에서는
    ///   freediveUsesDepth가 항상 참이라 `count < 2` 하나로 스쿠버 로그가 프리다이브 카드로 빠졌고, 서브잠수가
    ///   없으니 'Session / Recording…'이 찍혔다 — 끝난 다이브가 '기록 중'이라고 말했다. 샘플 없는 스쿠버 로그
    ///   (보존 정리 · 크래시 복구 finalize)는 그래프가 스스로 '수심 데이터 없음' 또는 'iPhone에 보관'을 말한다.
    @ViewBuilder
    private var depthGraphPage: some View {
        ScrollView {
            VStack(spacing: 8) {
                // 수심을 쓰지 않는 종목은 빈 수심 그래프 대신 세션의 잠수 목록을 보여준다.
                // v2.0.1 (감사 3라운드): 수심 종목(CWT/FIM)도 세션 로그는 `depthSamples: []`로 저장되므로
                //   그래프가 항상 비어 있었다(프로파일은 FreediveSubDive.depthSamples에 있다).
                if isFreedive {
                    if !freediveUsesDepth || dive.depthSamples.count < 2 {
                        freediveSubDiveCard
                    } else {
                        scubaDepthGraph
                    }
                } else {
                    scubaDepthGraph
                }
            }
            .padding(.horizontal, 6)
        }
    }

    private var scubaDepthGraph: some View {
        DepthGraphView(
            samples: dive.depthSamples,
            maxDepth: dive.maxDepth,
            emptyText: dive.depthProfileMovedToiPhone
                ? "log.depth_on_iphone".localized
                : "log.no_depth_data".localized
        )
    }

    /// 서브잠수 목록 — 번호 / 시간(또는 거리) / 직전 수면휴식.
    private var freediveSubDiveCard: some View {
        let subs = freediveSubs
        let accent = DiveMode.freedive.primaryColor
        return VStack(alignment: .leading, spacing: 6) {
            Text("freedive.metric.session".localized)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundColor(DiveColors.labelSecondary)
                .lineLimit(1)

            if subs.isEmpty {
                // v2.1 (2026-09-22, 전체 점검): 저장된 로그에 'Recording…'(freedive.profile.pending — 라이브 화면 문구)을
                //   찍지 않는다. 기록된 서브잠수가 없으면 목록의 대표값처럼 '—'.
                Text("—")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundColor(DiveColors.labelSecondary)
                    .lineLimit(1)
            } else {
                ForEach(subs) { sub in
                    HStack(spacing: 4) {
                        Text("\(sub.index)")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundColor(accent)
                            .monospacedDigit()
                            .frame(width: 16, alignment: .leading)
                        Text(FreediveFormat.clock(sub.duration, padMinutes: true))
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundColor(.white)
                            .monospacedDigit()
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        if let dist = poolDistanceText(sub) {
                            Text(dist)
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundColor(accent)
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                        if sub.surfaceIntervalBefore > 0 {
                            Text(FreediveFormat.clock(sub.surfaceIntervalBefore))
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundColor(DiveColors.labelSecondary)
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(DiveColors.surfaceCard)
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(Color(white: 0.15), lineWidth: 1)
                )
        )
    }

    // MARK: - Page 3: Extra Info + Map

    private var extraInfoPage: some View {
        ScrollView {
            VStack(spacing: 8) {
                // Extra stats — 행이 없으면 카드 자체를 그리지 않는다(v2.1: 빈 카드가 회색 점으로 남았다).
                if extraStatsHasRows {
                    extraStatsCard
                }

                // Map
                if dive.hasLocation, let lat = dive.entryLatitude, let lon = dive.entryLongitude {
                    MapThumbnailView(
                        entryLatitude: lat,
                        entryLongitude: lon,
                        exitLatitude: dive.exitLatitude,
                        exitLongitude: dive.exitLongitude,
                        locationName: dive.locationName
                    )
                }
            }
            .padding(.horizontal, 6)
        }
    }

    private var extraStatsCard: some View {
        let cardBg = DiveColors.surfaceCard
        let hrSamples = dive.heartRateSamples
        // v2.1 (2026-09-22, 전체 점검): 최대 상승·최저 NDL은 1Hz 샘플에서 계산된다. 샘플 없이 저장된 로그
        //   (크래시 복구 finalize)는 '상승 0.0 · NDL 99'가 실측처럼 찍혔다 — 모르는 값은 '—'.
        let summaryKnown = dive.sampleDerivedSummaryIsKnown

        return VStack(spacing: 6) {
            if !hrSamples.isEmpty {
                let avgHR = hrSamples.map(\.bpm).reduce(0, +) / hrSamples.count
                let maxHR = hrSamples.map(\.bpm).max() ?? 0
                // 2.3 Datum (오너 결정 2026-09-27 §1.7): 기록된 심박은 경고가 아니다 — 플래그가 켜지면 빨강 대신 마젠타.
                detailRow(icon: "heart.fill", label: "log.avg_hr".localized,
                          value: "\(avgHR) bpm", color: DatumWatchPalette.heart(legacy: DiveColors.heartRate))
                detailRow(icon: "heart.fill", label: "log.max_hr".localized,
                          value: "\(maxHR) bpm", color: DatumWatchPalette.heart(legacy: DiveColors.heartRate))
            }

            // v2.0.1 (감사 3라운드): 상승 속도도 프리다이브 전체에서 미기록이다(저장부 maxAscentRate: 0).
            if !isFreedive {
                detailRow(icon: "arrow.up", label: "log.max_ascent".localized,
                          value: logFmtAscent(dive.maxAscentRate, known: summaryKnown), color: DiveColors.ascent)
            }

            // v2.1 (2026-09-22, 전체 점검): 99는 DecoEngine의 '무제한' 센티넬이다 — 라이브 화면은 ∞로 그리는데
            //   로그는 초록 '99 min'을 찍었다. 단위 "min"은 리터럴로 둔다(NDL/TTS 단위 오너 결정 —
            //   InstrumentUnitConventionTests). NDL 색은 값을 알 때만(상태 술어) — 모르는 값('—')에는 칠하지 않는다.
            if dive.diveMode == "scuba" {
                detailRow(icon: "gauge", label: "display.field.ndl".localized,
                          value: DiveLogRecordText.ndlText(ndlMin: dive.ndlMin, known: summaryKnown),
                          color: summaryKnown ? DiveColors.ndlColor(for: dive.ndlMin) : Color(white: 0.7))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(cardBg)
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(Color(white: 0.15), lineWidth: 1)
                )
        )
    }

    // MARK: - Components

    private var modeBadge: some View {
        // Drive badge identity from the recorded DiveMode: scuba → blue, freedive → orange.
        let mode = DiveMode(rawValue: dive.diveMode) ?? .scuba
        let isScuba = mode == .scuba
        return HStack(spacing: 3) {
            Image(systemName: isScuba ? "water.waves" : "figure.water.fitness")
                .font(.system(size: 9))
            Text(mode.localizedName)   // v1.1.5 (2026-07): "Scuba" 하드코딩 → 로컬라이즈
                .font(.system(size: 10, weight: .bold, design: .rounded))
        }
        .foregroundColor(.white)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(mode.primaryColor)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func detailRow(icon: String, label: String, value: String, color: Color) -> some View {
        HStack {
            Image(systemName: icon)
                .font(.system(size: 10))
                .foregroundColor(color)
                .frame(width: 16)
            Text(label)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(DiveColors.labelSecondary)
            Spacer()
            Text(value)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundColor(.white)
                .monospacedDigit()
        }
    }
}

#endif
