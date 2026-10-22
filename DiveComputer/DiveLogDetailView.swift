import SwiftUI
import Charts
import MapKit

struct DiveLogDetailView: View {
    let log: DiveLog
    var report: DiveReport? = nil  // Optional AI report (매칭된 경우)
    @ObservedObject var viewModel: iPhoneDiveViewModel

    @State private var showSharePreview = false
    // v1.1.2 (2026-06): 다이브 후 로그 편집 시트(위치명/메모/버디)
    @State private var showEditSheet = false
    /// 펼친 랩(서브잠수)의 id — 탭하면 수심 프로파일 그래프 표시
    @State private var expandedDiveID: UUID? = nil

    private var mode: DiveMode { log.diveMode ?? .scuba }
    private var modeColor: Color { mode.primaryColor }

    /// 스크롤 내용의 아래 여백. Datum(2026-09-28, 추가 결정 5 하단 여백): 기존 커스텀 탭 바가 덮던 아래 16pt는 시스템 탭 바에서
    ///   빈 띠로 드러난다 — 그 몫만 뺀다(TabBarBottomClearance). 플래그는 body 밖에서 읽는다: body는 플래그로 갈리지 않는다
    ///   (DatumProfileChartTests P7 — 섹션 순서 계약).
    private var scrollBottomPadding: CGFloat {
        TabBarBottomClearance.bottomPadding(legacy: DiveSpacing.lg, systemTabBar: UIRenewal.usesSystemTabBar)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: DiveSpacing.xl) {
                // 헤더 카드
                headerCard

                if mode.isFreedive {
                    // ── 프리다이빙 세션 — 서브잠수 테이블 (스쿠버 NDL/감압/SAC 섹션과 분리) ──
                    freediveSubDiveSection
                    // v2.1: 편집 시트의 버디·메모 — 비어 있으면 그리지 않는다
                    logNotesSection
                    // 2.2: 잠수별 분석(하강·상승 속도, 바닥 시간 / STA 정지 / DYN 페이스) — FreediveAnalysisCard.swift.
                    //   메모는 비어 있으면 그리지 않으므로 대개 세션 표 바로 아래에 온다.
                    FreediveAnalysisCard(log: log, depthUnit: viewModel.settings.depthUnit, accent: modeColor)

                    if log.entryPoint != nil || log.exitPoint != nil {
                        diveMapSection
                    }
                    waterTempSection
                    linkedPhotosSection
                } else if UIRenewal.phase3Provenance {
                    // ── Phase 3 (§C-5): Overview → Analysis → Safety & Gas → Route → Media ──
                    // ① Overview = 헤더 카드(출처 뱃지 포함, 위) + 프로파일 차트 — 수심·시간은 헤더 1곳만.
                    profileChart

                    // ② Analysis — AI 리포트. v2.1 (오너 결정 2026-09-21): §C-5 원안은 분석을 **맨 끝**에 뒀지만,
                    //   경로까지 있는 Full record 로그에서 실측 4화면을 스크롤해야 나왔다(헤더·프로파일·세부·가스·수온·
                    //   지도·3D·인사이트·사진 뒤). 레거시가 2026-05-28에 "6번째 섹션 → 사용자가 도달 못함"으로 위로
                    //   올렸던 바로 그 상태로 되돌아간 것이고, 'AI 분석은 이 앱의 차별점'이라는 오너 원칙과 어긋난다.
                    //   측정 기록(헤더·프로파일)을 먼저 보여 주는 원안의 의도는 지키고, 그 바로 아래에 둔다.
                    aiSection

                    // ③ Safety & Gas — 세부(중복 수심·시간 행 제거)·가스(종료압·SAC 추정 태그)·No-Fly·수온(출처 병기)
                    detailsSection
                    // v2.1 (2026-09-22, 전체 점검): 편집 시트에서 적은 버디·메모. 종전에는 저장만 되고 어느 화면도
                    //   그리지 않아(상세·로그북·공유 카드 모두) 다이버는 저장이 안 된 줄 알았다. 비어 있으면 그리지 않는다.
                    logNotesSection
                    if log.noFlyUntil != nil {
                        noFlySection
                    }
                    waterTempSection

                    // ④ Route — 지도/3D (기존 dead-reckoning 추정 고지 유지)
                    if log.entryPoint != nil || log.exitPoint != nil {
                        diveMapSection
                    } else {
                        noGPSHintBanner
                    }
                    if let samples = log.routeSamples, !samples.isEmpty {
                        underwater3DSection(samples: samples)
                        if let metrics = log.routeMetrics {
                            RouteInsightsGrid(metrics: metrics, pathLength: metrics.pathLengthM,
                                              depthUnit: viewModel.settings.depthUnit)
                        }
                    }

                    // ⑤ Media — 연결 사진(Studio 진입점)
                    linkedPhotosSection
                } else {
                    // v5 (2026-05-28): AI 리포트를 상단으로 — 가장 가치 있는 기능 노출.
                    // 이전: 6번째 섹션 (스크롤 끝) → 사용자가 도달 못함.
                    aiSection

                    // 다이빙 지도 (입수/출수 포인트)
                    if log.entryPoint != nil || log.exitPoint != nil {
                        diveMapSection
                    } else {
                        // v1.2 (2026-06 실사용 점검): GPS가 없으면 지도 섹션이 통째로 사라져
                        // 위치 권한을 꺼둔 사용자가 앱 결함으로 오인 — 한 줄 안내 배너로 대체
                        noGPSHintBanner
                    }

                    // Estimated Dive Route — 3D 메인 + Insights 카드
                    if let samples = log.routeSamples, !samples.isEmpty {
                        underwater3DSection(samples: samples)
                        if let metrics = log.routeMetrics {
                            RouteInsightsGrid(metrics: metrics, pathLength: metrics.pathLengthM,
                                              depthUnit: viewModel.settings.depthUnit)
                        }
                    }

                    // 프로필 차트 (수심 + 수온)
                    profileChart

                    // 상세 정보
                    detailsSection
                    // v2.1: 편집 시트의 버디·메모
                    logNotesSection

                    // 수온 정보
                    waterTempSection

                    // 비행금지 시간
                    if log.noFlyUntil != nil {
                        noFlySection
                    }

                    // 연결된 사진 (Studio)
                    linkedPhotosSection
                }
            }
            .padding(.horizontal, DiveSpacing.lg)
            .padding(.top, DiveSpacing.lg)
            // Datum(2026-09-28, 추가 결정 5 하단 여백): 플래그 OFF는 종전 .padding(DiveSpacing.lg)와 같은 16pt 사방 여백이다.
            .padding(.bottom, scrollBottomPadding)
        }
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .navigationTitle("log.dive_detail".localized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showSharePreview = true
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                }
                // v1.2 (2026-06 정밀): 공유 버튼 VoiceOver 레이블 (아이콘만이라 기존 share.share 키 재사용)
                .accessibilityLabel(Text("share.share".localized))
            }
            // v2.2 (lane A): 이 다이브 내보내기(CSV·UDDF·JSON) — 시트 상태는 버튼이 스스로 든다
            ToolbarItem(placement: .topBarTrailing) { DiveLogExportToolbarButton(log: log) }
            // v1.1.2 (2026-06): 다이브 후 로그 편집(연필) — 위치명/메모/버디 수정 시트 진입
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showEditSheet = true
                } label: {
                    Image(systemName: "square.and.pencil")
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                }
                .accessibilityLabel(Text("common.edit".localized))
            }
        }
        .sheet(isPresented: $showEditSheet) {
            EditDiveLogView(log: log, viewModel: viewModel)
        }
        .sheet(isPresented: $showSharePreview) {
            DiveLogSharePreviewSheet(
                log: log,
                depthUnit: viewModel.settings.depthUnit,
                temperatureUnit: viewModel.settings.temperatureUnit
            )
        }
    }

    // MARK: - Header Card

    // (EditDiveLogView는 파일 하단에 정의 — 다이브 후 로그 편집 시트)

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            // 모드 배지 + 날짜
            HStack {
                // 다이빙 모드 배지
                HStack(spacing: DiveSpacing.xs) {
                    Image(systemName: mode.icon)
                        .font(DiveTypography.Phone.caption)
                    Text(log.diveMode?.localizedName ?? DiveMode.scuba.localizedName)
                        .font(DiveTypography.Phone.caption)
                }
                .foregroundColor(DatumStatusInk.modeChipForeground(datum: UIRenewal.datumSurfaces))
                .padding(.horizontal, DiveSpacing.sm)
                .padding(.vertical, DiveSpacing.xs)
                // v2.1 (2026-09-22, 전체 점검): 흰 글자 밑은 AA 고정 딥 톤만 — modeColor는 다크에서 밝아져
                //   (프리다이브 #FF8C2B 2.3:1, 스쿠버 #3B82F6 3.7:1) 배지 글자가 읽히지 않았다.
                // Datum(2026-09-28, §1.1): 채운 파랑·주황 알약 → '전체 기록'과 같은 중립 칩(DatumStatusInk).
                .background(DatumStatusInk.modeChipFill(mode, datum: UIRenewal.datumSurfaces))
                .clipShape(Capsule())

                // v2.0.2 (디자인 검토): 다이빙 번호는 측정값이 아니라 식별자다 — 최대 수심·시간과 한 줄에
                //   스탯으로 서 있으면 위계가 깨진다(60pt 옆에 17pt '8'). 모드 배지 옆 작은 '#8'로 옮긴다.
                //   VoiceOver는 종전 라벨(log.dive_number)을 그대로 읽는다.
                Text("#\(log.totalDives)")
                    .font(DiveTypography.Phone.caption.weight(.semibold))
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .monospacedDigit()
                    .accessibilityLabel(Text("\("log.dive_number".localized) \(log.totalDives)"))

                Spacer()

                if let location = log.location {
                    HStack(spacing: DiveSpacing.xs) {
                        // Datum(2026-09-28 리뷰): 장소·날짜 글리프는 옆 글자의 표지 — 중립(DatumStatusInk). 플래그 OFF는 종전 모드 색.
                        Image(systemName: "mappin.circle.fill")
                            .foregroundColor(DatumStatusInk.detailMetaGlyph(mode, datum: UIRenewal.datumSurfaces))
                        Text(location)
                            .font(DiveTypography.Phone.caption)
                    }
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                }
            }

            // 날짜
            HStack {
                Image(systemName: "calendar")
                    .foregroundColor(DatumStatusInk.detailMetaGlyph(mode, datum: UIRenewal.datumSurfaces))
                // 2.2 (lane timezone): 다이브 현지 시각 — 귀국 후에도 찍힌 시각이 바뀌지 않는다.
                Text(DiveLocalTime.dateTime(log.date, date: .long, time: .shortened, in: log.displayTimeZone))
                    .font(DiveTypography.Phone.cardTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
            }
            // 2.2 (lane timezone): 찍힌 시각의 시계가 이 기기와 다를 때만 — '다이브 현지 시각 (GMT+8)' / '(추정)' / '시간대 정보 없음'.
            if let zoneCaption = DiveTimeZoneCaption.text(stamp: log.timeZoneStamp, date: log.date) {
                Text(zoneCaption)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Phase 3 (§F-3): 기록 출처 뱃지 — Full record / 부분 측정. v2.1: '부분 측정'은 탭하면 빠진 항목이 펼쳐진다.
            if UIRenewal.phase3Provenance {
                ProvenanceDisclosure(log: log)
            }

            // 주요 통계 — 로그의 대표값(최대 수심 / DYN·DNF 최장 거리 / STA 최장 정지 / 잠수 횟수)을 히어로로 강조
            HStack(alignment: .top, spacing: DiveSpacing.xl) {
                // v2.1 (2026-09-22, 전체 점검): 종전 조건은 `maxDepth > 0.05`뿐이라, Ultra가 풀에서 잰 DYN/DNF의
                //   부수 수심(1–2 m)이 75 m 다이내믹의 대표값으로 섰다. 판정은 LogHeadline 한 곳(공유 카드와 공통).
                switch LogHeadline.resolve(log) {
                case .maxDepth(let meters):
                    StatItem(title: "log.max_depth".localized, value: UnitConversion.formatDepth(meters, unit: viewModel.settings.depthUnit), emphasized: true)
                case .distance(let value, let unitSymbol):
                    StatItem(title: "freedive.stat.longest_distance".localized, value: "\(value) \(unitSymbol)", emphasized: true)
                case .longestHold(let seconds):
                    StatItem(title: "freedive.stat.longest_static".localized, value: formatDuration(seconds), emphasized: true)
                case .diveCount(let count):
                    StatItem(title: "freedive.stat.dives".localized, value: "\(count)", emphasized: true)
                case .none:
                    EmptyView()
                }
                // v2.0.2 (디자인 검토): 세션 시간은 분 단위 — '46분 0초'의 초는 이 자리에서 잡음이다.
                //   1분 미만(짧은 STA 세션 등)만 초를 남긴다. 서브잠수 표의 초 표기는 formatDuration 그대로.
                StatItem(title: "log.time".localized, value: formatSessionDuration(log.duration))
            }
        }
        .premiumCard(.hero)
    }

    // MARK: - Freedive 세션 (서브잠수 테이블)

    private var freediveSubDives: [FreediveSubDive] {
        (log.freediveSubDives ?? []).sorted { $0.index < $1.index }
    }
    // v2.0 (P2): 종목 판단은 로그의 종목 태그(freediveDiscipline)를 1순위로 — 데이터 휴리스틱은
    //   태그 없는 구버전 로그 폴백. (랩 미입력 DYN/DNF가 '수심 종목'처럼 표시되던 문제 수정.)
    private var freediveTag: String { log.freediveDiscipline ?? "" }
    private var freediveTagIsDynamic: Bool { freediveTag == "DYN" || freediveTag == "DNF" }

    // v1.1.7 (2026-09, 출시 감사): DYN/DNF 거리는 **기록 당시 풀 단위**로 보여준다. 저장은 항상 m지만,
    //   다이버가 세는 숫자는 랩 × 풀 길이(야드 풀이면 야드)다. 종전에는 22.86 m를 Int로 잘라
    //   "3 laps × 22m"로 찍혀, 워치가 보여준 "3 x 25yd = 75yd"와 다른 값이 로그에 남았다.
    //   v2.1 (2026-09-22, 전체 점검): 규칙은 LogHeadline에 하나 — 헤더 히어로·공유 카드가 같은 값을 찍는다.
    private func poolUnitSymbol(_ sub: FreediveSubDive) -> String { LogHeadline.poolUnitSymbol(sub) }
    private func inPoolUnit(_ meters: Double, _ sub: FreediveSubDive) -> Int {
        LogHeadline.inPoolUnit(meters, sub)
    }
    /// STA(수심 미사용) 여부 — 태그 우선, 폴백: 모든 서브잠수 maxDepth ≈ 0
    private var freediveIsApnea: Bool {
        if freediveTag == "STA" { return true }
        if freediveTagIsDynamic || ["CWT","CWTB","FIM"].contains(freediveTag) { return false }
        return !freediveSubDives.isEmpty && freediveSubDives.allSatisfy { $0.maxDepth <= 0.01 }
    }
    private var freediveIsDynamic: Bool {
        freediveTagIsDynamic || freediveSubDives.contains { ($0.distance ?? 0) > 0 }
    }
    /// v2.0: 실측 거리(랩×풀길이) 기록 여부 — lapCount가 있으면 실측, 없이 distance만 있으면 구버전 목표값.
    private var freediveHasMeasuredDistance: Bool {
        freediveSubDives.contains { ($0.lapCount ?? 0) > 0 }
    }
    /// 테이블 메인 컬럼 헤더 키 — 행 값(freediveColMain)의 우선순위(거리>수심>정지)와 일치시켜
    ///   DYN에서 수심이 함께 기록돼도 헤더와 값이 어긋나지 않게. 판정은 FreediveSessionTable(순수 함수).
    private var freediveColumnHeaderKey: String {
        FreediveSessionTable.headerKey(subs: freediveSubDives, tag: freediveTag)
    }
    /// v2.1 (2026-09-22, 전체 점검): STA는 메인 열('정지')이 곧 정지 시간이다 — 같은 값을 '시간' 열에 한 번 더
    ///   두지 않는다. 종전에는 '정지' 열이 모든 행에서 "—"였고 정지 시간은 옆의 '시간' 열에 있었다.
    private var freediveShowsTimeColumn: Bool {
        FreediveSessionTable.showsTimeColumn(headerKey: freediveColumnHeaderKey)
    }

    // 프리다이브 테이블 컬럼 폭 — 헤더와 데이터 행이 같은 상수를 공유해 세로 정렬을 맞춘다.
    private let fdIdxW: CGFloat = 30
    private let fdTimeW: CGFloat = 60
    private let fdRestW: CGFloat = 60
    private let fdChevW: CGFloat = 12

    @ViewBuilder
    private var freediveSubDiveSection: some View {
        let subs = freediveSubDives
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            HStack {
                Image(systemName: "wind").foregroundColor(modeColor)
                Text("freedive.session.title".localized)
                    .font(DiveTypography.Phone.sectionTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                // v2.0: 종목 태그(CWT/CWTB/FIM/STA/DYN/DNF) — 로그에 기록된 값(휴리스틱 아님)
                if let tag = log.freediveDiscipline, !tag.isEmpty {
                    Text(tag)
                        .font(DiveTypography.Phone.caption).fontWeight(.heavy)
                        .foregroundColor(modeColor)
                        .padding(.horizontal, DiveSpacing.sm).padding(.vertical, 2)
                        .background(modeColor.opacity(0.14))
                        .clipShape(Capsule())
                }
                Spacer()
                Text(String(format: "freedive.session.count".localized, locale: .current, subs.count))
                    .font(DiveTypography.Phone.label)
                    .foregroundColor(modeColor)
                    .monospacedDigit()
            }
            .padding(.horizontal, DiveSpacing.xs)

            if subs.isEmpty {
                Text("freedive.session.empty".localized)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .premiumCard(.medium)
            } else {
                // 요약 통계
                HStack(spacing: DiveSpacing.xl) {
                    StatItem(title: "freedive.stat.dives".localized, value: "\(subs.count)")
                    // v1.1.7 (2026-09, 출시 감사 P2): DYN/DNF는 수심이 종목의 값이 아니다 —
                    //   워크아웃 부수 수심(~1 m)이거나, HK-off 타이머 전용 세션이면 0이다.
                    //   아래 표의 수심 열이 이미 같은 이유로 DYN/DNF를 제외하는데(P2) 이 요약만
                    //   빠져 있어 "MAX DEPTH 0.0 m"가 세션 대표값처럼 찍혔다.
                    if !freediveIsApnea, !freediveTagIsDynamic,
                       let maxD = subs.map(\.maxDepth).max(), maxD > 0.05 {
                        StatItem(title: "log.max_depth".localized,
                                 value: UnitConversion.formatDepth(maxD, unit: viewModel.settings.depthUnit))
                    }
                    StatItem(title: (freediveIsApnea ? "freedive.stat.longest_static" : "freedive.stat.longest_dive").localized,
                             value: formatDuration(subs.map(\.duration).max() ?? 0))
                    if freediveIsDynamic, let maxDist = subs.compactMap(\.distance).max(), maxDist > 0 {
                        // v2.0: 랩 기반 실측 거리는 "최장 거리", 구버전 목표값만 있으면 "목표 거리"로 정직 표기.
                        //   거리 미입력 세션은 스탯 자체를 숨김("0 m" 오표기 방지, P2).
                        // v1.1.7: 최장 거리도 기록 당시 풀 단위로(위 poolUnitSymbol 주석 참조).
                        StatItem(title: (freediveHasMeasuredDistance ? "freedive.stat.longest_distance" : "freedive.stat.target_dist").localized,
                                 value: subs.first(where: { $0.distance == maxDist }).map {
                                     "\(inPoolUnit(maxDist, $0)) \(poolUnitSymbol($0))"
                                 } ?? "\(Int(maxDist)) m")
                    }
                }
                .premiumCard(.medium)

                // v2.0: 세션 시간 카드 — 실제 시작/종료 + 총 잠수/총 수면휴식 분리(실측, 추정 아님).
                //   freediveSurfaceRestTime이 있는 새 로그에서만 표시(구 로그는 시작이 추정값이라 숨김).
                if let rest = log.freediveSurfaceRestTime {
                    let sessionEnd = log.date.addingTimeInterval(log.duration + rest)
                    HStack(spacing: DiveSpacing.xl) {
                        StatItem(title: "freedive.session.span".localized,
                                 value: "\(timeOfDay(log.date))–\(timeOfDay(sessionEnd))")
                        StatItem(title: "freedive.session.dive_total".localized, value: formatDuration(log.duration))
                        StatItem(title: "freedive.session.rest_total".localized, value: formatDuration(rest))
                    }
                    .premiumCard(.medium)
                }

                // 수심 프로파일 (가장 깊은 잠수) — 프로파일이 있는 경우만
                freediveProfileHero(subs)

                // 서브잠수 테이블 (랩별 기록, 탭하면 해당 랩 수심 프로파일 펼침)
                VStack(spacing: 0) {
                    // 컬럼 헤더 — 데이터 행과 동일한 폭 상수 사용 + chevron 열 자리(fdChevW) 확보
                    HStack {
                        Text("#").frame(width: fdIdxW, alignment: .leading)
                        Text(freediveColumnHeaderKey.localized)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if freediveShowsTimeColumn {
                            Text("freedive.col.time".localized).frame(width: fdTimeW, alignment: .trailing)
                        }
                        Text("freedive.col.rest".localized).frame(width: fdRestW, alignment: .trailing)
                        Spacer().frame(width: fdChevW)
                    }
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                    .padding(.horizontal, DiveSpacing.md)
                    .padding(.vertical, DiveSpacing.sm)

                    Rectangle().fill(DiveColors.iphoneDivider).frame(height: 0.5)

                    ForEach(Array(subs.enumerated()), id: \.element.id) { idx, sub in
                        let hasProfile = (sub.depthSamples?.count ?? 0) > 1
                        // v2.0: 프로파일이 없어도 실측 시각/랩 정보가 있으면 펼침 허용(STA 시각 확인 등)
                        let hasDetail = hasProfile || sub.startedAt != nil || (sub.lapCount ?? 0) > 0
                        Button {
                            guard hasDetail else { return }
                            withAnimation(.easeInOut(duration: 0.2)) {
                                expandedDiveID = (expandedDiveID == sub.id) ? nil : sub.id
                            }
                        } label: {
                            HStack {
                                HStack(spacing: DiveSpacing.xxs) {
                                    Text("\(sub.index)").foregroundColor(modeColor)
                                    // 센서손실/강제종료로 마감된 불완전 잠수 표시(정상 기록과 구분, P3)
                                    if sub.incomplete == true {
                                        Image(systemName: "exclamationmark.triangle.fill")
                                            .font(DiveTypography.Phone.caption).foregroundColor(DiveColors.statAmber)
                                    }
                                }
                                .frame(width: fdIdxW, alignment: .leading)
                                Text(freediveColMain(sub))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                                if freediveShowsTimeColumn {
                                    Text(formatDuration(sub.duration))
                                        .frame(width: fdTimeW, alignment: .trailing)
                                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                                }
                                Text(sub.index == 1 ? "—" : formatDuration(sub.surfaceIntervalBefore))
                                    .frame(width: fdRestW, alignment: .trailing)
                                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                                Image(systemName: expandedDiveID == sub.id ? "chevron.up" : "chevron.down")
                                    .font(DiveTypography.Phone.caption)
                                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                                    .frame(width: fdChevW)
                                    .opacity(hasDetail ? 1 : 0)
                            }
                            .font(DiveTypography.Phone.body)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .padding(.horizontal, DiveSpacing.md)
                            .padding(.vertical, DiveSpacing.md)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!hasDetail)

                        // 펼침: 실측 시각/랩 정보 + 해당 랩 수심 프로파일 그래프
                        if expandedDiveID == sub.id {
                            VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                                // v2.0: 실제 시작–종료 시각(기록된 경우 — 구 로그는 없음)
                                if let st = sub.startedAt {
                                    HStack(spacing: DiveSpacing.xs) {
                                        Image(systemName: "clock")
                                            .font(DiveTypography.Phone.caption)
                                        Text(sub.endedAt.map { "\(timeOfDay(st)) – \(timeOfDay($0))" } ?? timeOfDay(st))
                                            .font(DiveTypography.Phone.caption).monospacedDigit()
                                    }
                                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                                }
                                // v2.0: 랩 기록(랩 × 풀길이 = 거리)
                                if let laps = sub.lapCount, laps > 0, let pool = sub.poolLength {
                                    Text(String(format: "freedive.subdive.laps_fmt".localized, locale: .current,
                                                laps, inPoolUnit(pool, sub), poolUnitSymbol(sub)))
                                        .font(DiveTypography.Phone.caption).monospacedDigit()
                                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                                }
                                if let samples = sub.depthSamples, samples.count > 1 {
                                    FreediveProfileChart(samples: samples, unit: viewModel.settings.depthUnit, color: modeColor)
                                        .frame(height: 110)
                                }
                            }
                            .padding(.horizontal, DiveSpacing.md)
                            .padding(.bottom, DiveSpacing.sm)
                        }

                        if idx < subs.count - 1 {
                            Rectangle().fill(DiveColors.iphoneDivider).frame(height: 0.5)
                                .padding(.leading, DiveSpacing.md)
                        }
                    }
                }
                .background(DiveColors.iphoneCard)
                .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous).stroke(DiveColors.iphoneCardBorder, lineWidth: 1))

                // 불완전 잠수가 하나라도 있으면 범례 — ⚠️ 의미 설명(P3)
                if subs.contains(where: { $0.incomplete == true }) {
                    HStack(spacing: DiveSpacing.xs) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(DiveTypography.Phone.caption).foregroundColor(DiveColors.statAmber)
                        Text("freedive.incomplete.note".localized)
                            .font(DiveTypography.Phone.caption).foregroundColor(DiveColors.iphoneLabelSecondary)
                    }
                    .padding(.top, DiveSpacing.xs)
                }
            }
        }
    }

    /// 서브잠수 메인 컬럼 — DYN/DNF=거리, STA=정지 시간, 수심=최대수심
    /// v2.0: 랩 기반 실측(lapCount 있음)은 평문 거리, 구버전(목표값 저장)만 "목표 N m"로 구분.
    ///   DYN/DNF 태그인데 거리 미입력이면 "—" (워크아웃 부수 수심을 종목 값처럼 보이지 않게, P2).
    /// v2.1 (2026-09-22, 전체 점검): 헤더가 '정지'(STA)면 이 열이 정지 시간을 싣는다 — 종전에는 마지막 "—"로
    ///   떨어져 '정지' 열 전체가 대시였다(시간 열은 이 경우 숨긴다, freediveShowsTimeColumn).
    private func freediveColMain(_ sub: FreediveSubDive) -> String {
        if let d = sub.distance, d > 0 {
            // 실측(랩×풀길이) — 기록 당시 풀 단위로 표기
            if let laps = sub.lapCount, laps > 0 { return "\(inPoolUnit(d, sub)) \(poolUnitSymbol(sub))" }
            return String(format: "freedive.subdive.target".localized, Int(d))     // 구버전 목표값
        }
        if freediveTagIsDynamic { return "—" }                                      // 랩 미입력 DYN/DNF
        if sub.maxDepth > 0.01 { return UnitConversion.formatDepth(sub.maxDepth, unit: viewModel.settings.depthUnit) }
        if FreediveSessionTable.mainColumnCarriesHold(headerKey: freediveColumnHeaderKey) {
            return formatDuration(sub.duration)
        }
        return "—"
    }

    /// 수심 프로파일 히어로 — 프로파일이 기록된 가장 깊은 잠수의 그래프.
    @ViewBuilder
    private func freediveProfileHero(_ subs: [FreediveSubDive]) -> some View {
        let withProfile = subs.filter { ($0.depthSamples?.count ?? 0) > 1 }
        if let deepest = withProfile.max(by: { $0.maxDepth < $1.maxDepth }),
           let samples = deepest.depthSamples {
            VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                HStack {
                    Image(systemName: "chart.xyaxis.line").foregroundColor(modeColor)
                    Text("freedive.profile.title".localized)
                        .font(DiveTypography.Phone.sectionTitle)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                    Spacer()
                    Text("#\(deepest.index) · \(UnitConversion.formatDepth(deepest.maxDepth, unit: viewModel.settings.depthUnit))")
                        .font(DiveTypography.Phone.label).foregroundColor(modeColor).monospacedDigit()
                }
                FreediveProfileChart(samples: samples, unit: viewModel.settings.depthUnit, color: modeColor)
                    .frame(height: 150)
            }
            .premiumCard(.large)
        }
    }

    // MARK: - Dive Map (입수/출수 포인트)

    private var diveMapSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            HStack {
                Image(systemName: "map.fill")
                    .foregroundColor(modeColor)
                Text("log.dive_point".localized)
                    .font(DiveTypography.Phone.sectionTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
            }
            .padding(.horizontal, DiveSpacing.xs)

            VStack(spacing: 0) {
                // 지도
                DivePointMapView(
                    entryPoint: log.entryPoint,
                    exitPoint: log.exitPoint,
                    waterTemp: log.waterTempAvg,
                    locationName: log.location,
                    temperatureUnit: viewModel.settings.temperatureUnit
                )
                .frame(height: 200)
                .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous))

                // 좌표 정보
                VStack(spacing: 0) {
                    if let entry = log.entryPoint {
                        HStack {
                            Image(systemName: "arrow.down.to.line")
                                .foregroundColor(DiveColors.statEmerald)
                                .font(DiveTypography.Phone.body)
                            Text("log.entry".localized)
                                .font(DiveTypography.Phone.body)
                                .foregroundColor(DiveColors.iphoneLabelPrimary)
                            Spacer()
                            Text(String(format: "%.5f, %.5f", entry.latitude, entry.longitude))
                                .font(DiveTypography.Phone.caption)
                                .foregroundColor(DiveColors.iphoneLabelSecondary)
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .textSelection(.enabled)
                        }
                        .padding(DiveSpacing.md)
                    }

                    if log.entryPoint != nil && log.exitPoint != nil {
                        Rectangle()
                            .fill(DiveColors.iphoneDivider)
                            .frame(height: 0.5)
                            .padding(.leading, DiveSpacing.lg)
                    }

                    if let exit = log.exitPoint {
                        HStack {
                            Image(systemName: "arrow.up.to.line")
                                .foregroundColor(DiveColors.statRose)
                                .font(DiveTypography.Phone.body)
                            Text("log.exit".localized)
                                .font(DiveTypography.Phone.body)
                                .foregroundColor(DiveColors.iphoneLabelPrimary)
                            Spacer()
                            Text(String(format: "%.5f, %.5f", exit.latitude, exit.longitude))
                                .font(DiveTypography.Phone.caption)
                                .foregroundColor(DiveColors.iphoneLabelSecondary)
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .textSelection(.enabled)
                        }
                        .padding(DiveSpacing.md)
                    }
                }
                .background(DiveColors.iphoneCard)
            }
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous)
                    .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
            )
        }
    }

    // MARK: - No GPS Hint Banner

    // v1.2 (2026-06 실사용 점검): 위치 권한 거부/미허용으로 GPS가 없는 로그에 표시하는 안내 배너.
    // 기존의 route.no_gps 배너는 estimatedRouteSection(데드 코드 — body 미참조) 안에만 있어
    // 실제로는 어떤 안내도 노출되지 않았다.
    private var noGPSHintBanner: some View {
        HStack(spacing: DiveSpacing.sm) {
            Image(systemName: "location.slash")
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
            Text("log.no_gps_hint".localized)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .premiumCard(.medium)
    }

    // MARK: - 3D Underwater Route Section

    private func underwater3DSection(samples: [DiveRouteSample]) -> some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            // v1.1.4 (2026-07 검증): 제스처 힌트는 3D 씬 내부 범례(routeLegend)가 담당 → 헤더 중복 제거(제목만).
            HStack(spacing: DiveSpacing.sm) {
                Image(systemName: "cube.transparent")
                    .foregroundColor(modeColor)
                Text("route.section.3d".localized)
                    .font(DiveTypography.Phone.sectionTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                Spacer()
            }
            .padding(.horizontal, DiveSpacing.xs)

            Underwater3DRouteView(samples: samples)
                .frame(height: 420)
                .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous)
                        .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
                )

            // Disclaimer
            HStack(spacing: DiveSpacing.xs) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.statAmber)
                Text("route.disclaimer".localized)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
            }
            .padding(.horizontal, DiveSpacing.xs)
        }
    }

    // MARK: - Water Temperature Section

    /// 수온 데이터 유무 — 없으면 섹션을 통째로 숨김("--" 노출 방지)
    private var hasWaterTempData: Bool {
        log.waterTempAvg != nil || log.waterTempMin != nil || log.waterTempMax != nil
    }

    @ViewBuilder
    private var waterTempSection: some View {
        if hasWaterTempData {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            HStack {
                Image(systemName: "thermometer.medium")
                    .foregroundColor(DiveColors.temperatureNonSeries)   // Datum: 글리프는 중립 — ink.temp는 차트 선에만
                Text("log.water_temp".localized)
                    .font(DiveTypography.Phone.sectionTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
            }
            .padding(.horizontal, DiveSpacing.xs)

            VStack(spacing: 0) {
                DetailRow(title: "log.water_temp_avg".localized, value: UnitConversion.formatTemp(log.waterTempAvg, unit: viewModel.settings.temperatureUnit))
                sectionDivider
                DetailRow(title: "log.water_temp_min".localized, value: UnitConversion.formatTemp(log.waterTempMin, unit: viewModel.settings.temperatureUnit))
                sectionDivider
                DetailRow(title: "log.water_temp_max".localized, value: UnitConversion.formatTemp(log.waterTempMax, unit: viewModel.settings.temperatureUnit))
            }
            .background(DiveColors.iphoneCard)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous)
                    .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
            )

            // Phase 3 (승인 조건 4): 수온 소스 미영속 — 사후 단정 금지, 정확 문구로 병기.
            // v2.0.1 (감사 3라운드, F033): 이 문구는 모든 로그에 대해 참인 사실(소스 미영속)이고 이미
            //   '센서 또는 추정'으로 헤지돼 있다 — IA 플래그(Release false)에 묶어 둘 이유가 없어 상시 표시.
            Text("provenance.temp_source_note".localized)
                .font(DiveTypography.Phone.microLabel)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
                .padding(.horizontal, DiveSpacing.xs)
        }
        }
    }

    // MARK: - Notes (버디·메모)

    /// v2.1 (2026-09-22, 전체 점검): 편집 시트(EditDiveLogView)에서 적은 버디·메모를 보여 준다.
    ///   종전에는 updateDiveLog가 저장만 하고 어떤 화면도 읽지 않아, 시트가 닫히면 적은 내용이 사라진 것처럼
    ///   보였다(다시 시트를 열어야만 보였다). 두 칸 다 비어 있으면 섹션 자체를 그리지 않는다 — 판정은 LogNotesDisplay.
    @ViewBuilder
    private var logNotesSection: some View {
        let buddy = LogNotesDisplay.buddy(log)
        let note = LogNotesDisplay.note(log)
        if buddy != nil || note != nil {
            VStack(alignment: .leading, spacing: DiveSpacing.md) {
                HStack {
                    Image(systemName: "note.text")
                        .foregroundColor(modeColor)
                    Text(LogNotesDisplay.sectionTitleKey(log).localized)
                        .font(DiveTypography.Phone.sectionTitle)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                }
                .padding(.horizontal, DiveSpacing.xs)

                VStack(alignment: .leading, spacing: 0) {
                    if let buddy {
                        DetailRow(title: "log.buddy".localized, value: buddy)
                        if note != nil { sectionDivider }
                    }
                    if let note {
                        Text(note)
                            .font(DiveTypography.Phone.body)
                            .foregroundColor(DiveColors.iphoneLabelPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(DiveSpacing.lg)
                            .accessibilityLabel(Text("log.notes".localized))
                            .accessibilityValue(Text(note))
                    }
                }
                .background(DiveColors.iphoneCard)
                .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous)
                        .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
                )
            }
        }
    }

    // MARK: - No-Fly Section

    private var noFlyHeaderGlyphColor: Color { NoFlySectionStyle.headerGlyphColor(datum: UIRenewal.datumSurfaces) }
    private var noFlyEndedColor: Color { NoFlySectionStyle.endedColor(datum: UIRenewal.datumSurfaces) }
    private var noFlyEndedGlyph: String { NoFlySectionStyle.endedGlyph(datum: UIRenewal.datumSurfaces) }

    private var noFlySection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            HStack {
                Image(systemName: "airplane")
                    .foregroundColor(noFlyHeaderGlyphColor)
                Text("log.no_fly".localized)
                    .font(DiveTypography.Phone.sectionTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
            }
            .padding(.horizontal, DiveSpacing.xs)

            VStack(spacing: DiveSpacing.md) {
                if let noFlyUntil = log.noFlyUntil {
                    // v1.2 (2026-06 정밀): 잔여시간/활성·해제 상태가 렌더 시점에 1회만 계산되어 멈추던 문제 수정.
                    // TimelineView(.periodic 60초)로 1분 주기 재평가하여 라이브 갱신. context.date를 현재시각 기준으로 사용.
                    // 2.2 (오너 결정 §17-1): 활성/해제는 이 로그 하나가 아니라 **지금의 제한**(모든 로그 + Live Activity 중
                    //   가장 늦은 대기)으로 정한다 — 두 번째 다이브의 대기가 돌고 있는데 첫 다이브 상세가 '최소 대기 종료'를
                    //   초록 체크로 띄웠다. 날짜 행도 같은 판정의 값을 쓴다(상태와 날짜가 서로 다른 말을 하지 않게).
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        let status = LogNoFlyStatus.evaluate(
                            logNoFlyUntil: noFlyUntil,
                            allNoFlyUntil: viewModel.logs.compactMap(\.noFlyUntil),
                            liveActivityEnd: NoFlyLiveActivityManager.shared.noFlyEndDate,
                            now: context.date)
                        let isActive = status.state == .active

                        VStack(spacing: DiveSpacing.md) {
                            HStack {
                                VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                                    Text(isActive ? "log.no_fly.active".localized : "log.no_fly.clear".localized)
                                        .font(DiveTypography.Phone.cardTitle)
                                        .foregroundColor(isActive ? DiveColors.ndlDanger : noFlyEndedColor)

                                    if isActive {
                                        let remaining = status.waitEnd.timeIntervalSince(context.date)
                                        let hours = Int(remaining) / 3600
                                        let minutes = (Int(remaining) % 3600) / 60
                                        Text(String(format: "log.no_fly.remaining".localized, hours, minutes))
                                            .font(DiveTypography.Phone.body)
                                            .foregroundColor(DiveColors.ndlDanger)
                                            .monospacedDigit()
                                        if status.setByAnotherDive {
                                            Text("log.no_fly.other_dive".localized)
                                                .font(DiveTypography.Phone.caption)
                                                .foregroundColor(DiveColors.iphoneLabelSecondary)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                }

                                Spacer()

                                Image(systemName: isActive ? "airplane.circle.fill" : noFlyEndedGlyph)
                                    .font(DiveTypography.Phone.metricNumber)
                                    .foregroundColor(isActive ? DiveColors.ndlDanger : noFlyEndedColor)
                            }

                            Rectangle()
                                .fill(DiveColors.iphoneDivider)
                                .frame(height: 0.5)

                            HStack {
                                Text("log.no_fly.available_at".localized)
                                    .font(DiveTypography.Phone.body)
                                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                                Spacer()
                                Text(status.waitEnd.formatted(date: .abbreviated, time: .shortened))
                                    .font(DiveTypography.Phone.cardTitle)
                                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                            }
                        }
                    }

                    Text("log.no_fly.dan_standard".localized)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                }
            }
            .premiumCard(.large)
        }
    }

    // MARK: - Linked Photos (Studio)

    private var linkedPhotosSection: some View {
        let projects = viewModel.photoProjects(for: log.id)
        return Group {
            if !projects.isEmpty {
                VStack(alignment: .leading, spacing: DiveSpacing.md) {
                    HStack {
                        Image(systemName: "camera.fill")
                            .foregroundColor(DiveColors.statCyan)
                        Text("log.photos".localized)
                            .font(DiveTypography.Phone.sectionTitle)
                            .foregroundColor(DiveColors.iphoneLabelPrimary)
                        Spacer()
                        Text("\(projects.count)")
                            .font(DiveTypography.Phone.label)
                            .foregroundColor(DiveColors.statCyan)
                            .monospacedDigit()
                    }
                    .padding(.horizontal, DiveSpacing.xs)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: DiveSpacing.md) {
                            ForEach(projects) { project in
                                NavigationLink(destination: PhotoEditorView(project: project, viewModel: viewModel)) {
                                    ZStack {
                                        if let thumb = PhotoStorageManager.shared.loadThumbnail(for: project.id) {
                                            Image(uiImage: thumb)
                                                .resizable()
                                                .scaledToFill()
                                                .frame(width: 100, height: 100)
                                                .clipped()
                                        } else {
                                            RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                                                .fill(DiveColors.iphoneCard)
                                                .frame(width: 100, height: 100)
                                                .overlay(
                                                    Image(systemName: "photo")
                                                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                                                )
                                        }
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                                            .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
                                    )
                                }
                                .pressAnimation()
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Profile Chart

    /// Datum(UIRenewal.datumProfileChart, 오너 결정 2026-09-27 §1.8): 실측 프로필이 있으면 수심을 주 차트로, 수온은 같은
    ///   시간축을 공유하는 아래 띠로 그린다(DatumProfileChart.swift — 이중 y축 매핑 없음). 플래그가 꺼져 있거나 프로필이
    ///   없으면 종전 차트(classicProfileChart)를 그대로 그린다 — 오늘 화면과 같다(§1.10).
    @ViewBuilder
    private var profileChart: some View {
        if UIRenewal.datumProfileChart, let real = realProfilePoints, !real.isEmpty {
            datumProfileChart(profile: real)
        } else {
            classicProfileChart
        }
    }

    private func datumProfileChart(profile: [DepthProfilePoint]) -> some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            HStack {
                Image(systemName: "chart.xyaxis.line")
                    .foregroundColor(DatumProfileInk.depth)
                    .accessibilityHidden(true)
                Text("log.dive_profile".localized)
                    .font(DiveTypography.Phone.sectionTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
            }
            .padding(.horizontal, DiveSpacing.xs)

            DatumProfileChart(
                profile: profile,
                markers: log.markers ?? [],
                logMaxDepthMeters: log.maxDepth,
                duration: log.duration,
                logHasTemperature: hasTempData,
                depthUnit: viewModel.settings.depthUnit,
                temperatureUnit: viewModel.settings.temperatureUnit,
                accessibilitySummary: String(format: "a11y.depth_profile_value".localized,
                    UnitConversion.formatDepth(log.maxDepth, unit: viewModel.settings.depthUnit),
                    formatDuration(log.duration))
            )
            .premiumCard(.large)
        }
    }

    private var classicProfileChart: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            HStack {
                Image(systemName: "chart.xyaxis.line")
                    .foregroundColor(modeColor)
                Text("log.dive_profile".localized)
                    .font(DiveTypography.Phone.sectionTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
            }
            .padding(.horizontal, DiveSpacing.xs)

            VStack(spacing: DiveSpacing.sm) {
                depthChart
                timeLabels
            }
            .premiumCard(.large)
        }
    }

    private var hasTempData: Bool {
        log.waterTempAvg != nil || log.waterTempMin != nil || log.waterTempMax != nil
    }

    private var tempRange: (min: Double, max: Double) {
        let avgFallback = log.waterTempAvg ?? 20.0
        let minT = log.waterTempMin ?? (avgFallback - 2.0)
        let maxT = log.waterTempMax ?? (avgFallback + 2.0)
        let padding = Swift.max((maxT - minT) * 0.3, 1.0)
        return (min: minT - padding, max: maxT + padding)
    }

    private var depthChart: some View {
        VStack(spacing: DiveSpacing.sm) {
            // 범례 (Legend)
            HStack(spacing: DiveSpacing.lg) {
                HStack(spacing: DiveSpacing.xs) {
                    Circle()
                        .fill(modeColor)
                        .frame(width: 8, height: 8)
                    // v2.0 (감사): 범례 단위도 사용자 설정을 따른다(축과 어긋나지 않게).
                    Text(String(format: "log.chart.depth".localized, viewModel.settings.depthUnit.symbol))
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                }
                if hasPlottableTempData {
                    HStack(spacing: DiveSpacing.xs) {
                        Circle()
                            .fill(DiveColors.temperature)
                            .frame(width: 8, height: 8)
                        // v2.0 (2026-09, 전체 감사): 범례가 "(°C)"로 고정돼 있었는데 축은 사용자 단위(°F)로
                        //   그려져, 한 차트에서 범례와 축이 서로 다른 단위를 말했다.
                        Text(String(format: "log.chart.temp".localized, viewModel.settings.temperatureUnit.symbol))
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                    }
                }
                Spacer()
            }

            // 차트 + 오른쪽 Y축
            HStack(spacing: 0) {
                depthChartContent
                    .frame(height: 200)

                // 오른쪽 수온 Y축 (수온 데이터 있을 때만)
                // v5 r (2026-05-29): 사용자 온도 단위 변환 + 단위 심볼 캡션 (이중축 명확화)
                if hasPlottableTempData {
                    let range = tempRange
                    let tu = viewModel.settings.temperatureUnit
                    let conv: (Double) -> Int = { c in
                        Int((tu == .fahrenheit ? UnitConversion.celsiusToFahrenheit(c) : c).rounded())
                    }
                    VStack {
                        Text("\(conv(range.max))\(tu.symbol)")
                            .font(DiveTypography.Phone.microLabel)
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                        Spacer()
                        Text("\(conv((range.min + range.max) / 2))\(tu.symbol)")
                            .font(DiveTypography.Phone.microLabel)
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                        Spacer()
                        Text("\(conv(range.min))\(tu.symbol)")
                            .font(DiveTypography.Phone.microLabel)
                            .foregroundColor(DiveColors.iphoneLabelTertiary)
                    }
                    .frame(width: 30, height: 200)
                    .padding(.leading, DiveSpacing.xxs)
                }
            }
        }
        // v2.0.1 (감사 3라운드): Swift Charts 차트는 스크린리더에 그대로는 무음이다. 이 화면의 형제
        //   차트 셋(위험도·SAC·심박)과 DiveReportView의 같은 수심 차트는 이미 요약을 읽어 주는데
        //   로그 상세의 수심 프로파일만 빠져 있었다 — VoiceOver 사용자에게는 화면에서 가장 큰 그래프가
        //   존재하지 않는 것과 같다. 키는 이미 14/14로 존재한다(DiveReportView가 쓰는 것과 동일).
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("a11y.depth_profile_chart".localized))
        .accessibilityValue(Text(String(format: "a11y.depth_profile_value".localized,
            UnitConversion.formatDepth(log.maxDepth, unit: viewModel.settings.depthUnit),
            formatDuration(log.duration))))
    }

    /// v3.3: 실제 다이빙 프로필 데이터 우선 사용
    /// DiveReport.depthProfile에 저장된 실제 수심 샘플을 사용 → 급상승/이상 프로필 정확히 표시
    /// v2.1 (2026-09-22, 전체 점검): 리포트만 읽던 것을 **로그 자신의 1 Hz routeSamples**로 이어 받는다.
    ///   합성 리포트(depthProfile nil)·리포트 보관 윈도우(최신 50개) 밖·diveSamples 전송 실패 로그는 실측 트랙이
    ///   있는데도 "샘플 데이터가 기록되지 않았습니다"를 찍었고, 액션 버튼 마커도 사라졌다 — 같은 로그의 공유 카드는
    ///   routeSamples로 실제 곡선을 그리고 있었다. 판정은 LogProfileSource(순수 함수), 둘 다 없을 때만 placeholder.
    private var realProfilePoints: [DepthProfilePoint]? {
        LogProfileSource.points(reportProfile: viewModel.report(for: log)?.depthProfile,
                                routeSamples: log.routeSamples)
    }


    @ViewBuilder
    private var depthChartContent: some View {
        if let real = realProfilePoints, !real.isEmpty {
            // v3.3: 실제 수심 프로필 사용 (리포트 실측 → 없으면 로그의 routeSamples)
            realDepthChart(profile: real)
        } else {
            // 리포트 실측도 routeSamples도 없음 → 안내 placeholder
            syntheticDepthChart
        }
    }

    /// v3.3: 실제 프로필 데이터 기반 차트
    /// v1.1.7 (2026-08, 사용자 피드백): 수면 0m를 **위**, 깊을수록 **아래**로 그린다(다이브 프로필 관례 —
    ///   프리다이브 차트·AI 리포트 차트·공유 카드와 동일). 이전엔 0m가 하단 기준이라 프로필이 뒤집혀 보였고,
    ///   수온 오버레이 매핑(mapTempToDepthScale: 고온→0=상단 가정)이 실제 축과 반대로 그려져 오른쪽 수온 눈금과도
    ///   어긋났다. FreediveProfileChart와 같은 방식(-depth 플롯 + 라벨 부호 반전)으로 통일.
    /// 차트 세로 스케일 최대 깊이 — 요약 maxDepth와 실제 샘플 최대치 중 큰 값 기준.
    /// v1.1.7 (감사): 요약 로그의 maxDepth가 샘플 최대보다 작은 경우(부분 측정·요약 선도착) 샘플이
    ///   도메인 밖으로 그려져 플롯 영역을 벗어나던 문제 방지 — 수온 매핑도 같은 스케일을 쓴다.
    private var chartDepthMax: Double {
        let sampleMax = realProfilePoints?.map(\.depth).max() ?? 0
        return max(1.0, max(log.maxDepth, sampleMax) * 1.2)
    }

    /// v1.1.7 (감사): 실측 프로필에 표시 가능한 수온 샘플이 실제로 있는가 — 요약 min/max만 있고
    ///   샘플 수온이 전부 없으면 범례·우측 수온 축이 '선 없는 수온'을 표시하던 문제의 게이트.
    /// v2.1 (2026-09-22, 전체 점검): 프로필이 없을 때 `hasTempData`를 그대로 돌려줘, 빈 placeholder 옆에 수온
    ///   범례와 °C 세 눈금 축이 떠 있었다 — 실제로 그려지는 수온 선이 있을 때만 참이다.
    private var hasPlottableTempData: Bool {
        LogProfileSource.hasPlottableTemperature(profile: realProfilePoints, logHasTemperature: hasTempData)
    }

    /// v1.1.7 (감사): 수온 점선을 '연속 구간'별로 분리 — 중간에 수온이 없는 샘플 구간을 직선으로
    ///   이어 붙여 측정치처럼 보이게 하던 문제 방지. (runIndex, [(t, temp)]) 목록.
    private func tempRuns(in profile: [DepthProfilePoint]) -> [(run: Int, points: [(t: Int, temp: Double)])] {
        var runs: [(Int, [(Int, Double)])] = []
        var current: [(Int, Double)] = []
        for pt in profile {
            if let temp = pt.temp {
                current.append((pt.t, temp))
            } else if !current.isEmpty {
                runs.append((runs.count, current)); current = []
            }
        }
        if !current.isEmpty { runs.append((runs.count, current)) }
        return runs.map { (run: $0.0, points: $0.1) }
    }

    @ViewBuilder
    private func realDepthChart(profile: [DepthProfilePoint]) -> some View {
        let depthFloor = -chartDepthMax   // 차트 하단(음수 스케일)
        Chart {
            ForEach(profile.indices, id: \.self) { i in
                // v1.1.7 (감사): 도메인 클램프 — 음수 글리치 샘플(-depth > 0)이 범례 위로, 초과 샘플이
                //   플롯 아래로 새지 않게 [0, chartDepthMax]로 제한(+아래 chartPlotStyle clipped 벨트).
                let plottedDepth = -min(max(0, profile[i].depth), chartDepthMax)
                AreaMark(
                    x: .value("log.time".localized, profile[i].t),
                    yStart: .value("surface", 0.0),
                    yEnd: .value("field.depth".localized, plottedDepth)
                )
                .foregroundStyle(chartGradient)

                LineMark(
                    x: .value("log.time".localized, profile[i].t),
                    y: .value("field.depth".localized, plottedDepth)
                )
                .foregroundStyle(modeColor)
                .lineStyle(StrokeStyle(lineWidth: 2))
            }

            // v2.0 (오너 결정): 다이빙 중 액션 버튼으로 찍은 지점. 종전에는 이 버튼이 아무것도
            //   남기지 않아 다이버가 표시해 둔 순간을 나중에 볼 방법이 없었다.
            //   프로필 위의 점 하나로 그린다 — 시각과 수심이 실제로 관측된 값이다.
            ForEach(log.markers ?? []) { mark in
                PointMark(
                    x: .value("log.time".localized, Int(mark.seconds)),
                    y: .value("field.depth".localized, -min(max(0, mark.depth), chartDepthMax))
                )
                .symbol(.diamond)
                .symbolSize(70)
                .foregroundStyle(DiveColors.statAmber)
                .annotation(position: .top, spacing: 2) {
                    Image(systemName: "mappin")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(DiveColors.statAmber)
                }
            }

            if hasPlottableTempData {
                ForEach(tempRuns(in: profile), id: \.run) { segment in
                    ForEach(segment.points, id: \.t) { pt in
                        LineMark(
                            x: .value("log.time".localized, pt.t),
                            y: .value("Temp Mapped", -mapTempToDepthScale(pt.temp)),
                            series: .value("Series", "temp\(segment.run)")
                        )
                        .foregroundStyle(DiveColors.temperature)
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 3]))
                    }
                }
            }
        }
        .chartPlotStyle { $0.clipped() }
        .chartYScale(domain: depthFloor...0)
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisValueLabel {
                    if let neg = value.as(Double.self) {
                        // 음수 스케일 → 양수 깊이 라벨 (0m 상단). abs: -0.0이 "-0 m"로 찍히지 않게.
                        Text(UnitConversion.formatDepth(abs(neg), unit: viewModel.settings.depthUnit, fractionDigits: 0))
                            .font(DiveTypography.Phone.microLabel)
                            .foregroundColor(DiveColors.iphoneLabelSecondary)
                    }
                }
            }
        }
        .chartXAxis(.hidden)
        .chartLegend(.hidden)
    }

    /// v5 (2026-05-28): 실제 프로필 데이터 없을 때 placeholder.
    /// 이전 버전은 sin 기반 합성 차트를 실제처럼 그렸으나 사용자가 진짜 다이브 패턴으로
    /// 오인할 위험이 있어 차트 자체를 제거하고 max/avg 값만 명확히 표시.
    @ViewBuilder
    private var syntheticDepthChart: some View {
        VStack(spacing: DiveSpacing.md) {
            Image(systemName: "chart.xyaxis.line")
                .font(DiveTypography.Phone.metricNumber)
                .foregroundColor(DiveColors.iphoneLabelTertiary)

            Text("log.chart.no_profile".localized)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .multilineTextAlignment(.center)

            HStack(spacing: DiveSpacing.xl) {
                VStack(spacing: DiveSpacing.xxs) {
                    Text("log.max_depth".localized)
                        .font(DiveTypography.Phone.microLabel)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                    Text(UnitConversion.formatDepth(log.maxDepth, unit: viewModel.settings.depthUnit))
                        .font(DiveTypography.Phone.secondaryValue)
                        .foregroundColor(modeColor)
                        .monospacedDigit()
                }
                Rectangle()
                    .fill(DiveColors.iphoneCardBorder)
                    .frame(width: 1, height: 36)
                VStack(spacing: DiveSpacing.xxs) {
                    Text("log.avg_depth".localized)
                        .font(DiveTypography.Phone.microLabel)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                    Text(UnitConversion.formatDepth(log.avgDepth, unit: viewModel.settings.depthUnit))
                        .font(DiveTypography.Phone.secondaryValue)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                        .monospacedDigit()
                }
            }
            .padding(.top, DiveSpacing.xs)

            HStack(spacing: DiveSpacing.xs) {
                Image(systemName: "info.circle")
                    .font(DiveTypography.Phone.microLabel)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                Text("log.chart.no_profile_note".localized)
                    .font(DiveTypography.Phone.microLabel)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, DiveSpacing.md)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DiveSpacing.xxl)
    }

    private var timeLabels: some View {
        HStack {
            Text(formatDuration(0))
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
            Spacer()
            Text(formatDuration(log.duration))
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
        }
    }

    private var chartGradient: LinearGradient {
        LinearGradient(
            colors: [
                modeColor.opacity(0.3),
                modeColor.opacity(0.05)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// 수온 값을 수심 Y축 스케일(0 ~ maxDepth*1.2)에 매핑
    private func mapTempToDepthScale(_ temp: Double) -> Double {
        let range = tempRange
        let depthMax = chartDepthMax   // v1.1.7: 수심 라인과 동일 스케일(샘플 최대 반영)
        // 높은 온도 → 차트 상단(0), 낮은 온도 → 차트 하단(depthMax). realDepthChart는 -값으로 플롯(0m 상단)하므로
        // 호출부에서 부호를 반전해 넣는다 — 오른쪽 수온 눈금(상단 max/하단 min)과 일치.
        let span = range.max - range.min
        // 0~1 클램프: 프로필 샘플 온도가 로그 min/max 범위를 벗어나도(센서 스파이크·요약값 불일치)
        // 선이 차트 플롯 영역 밖으로 나가지 않게 한다.
        let normalized = min(1.0, max(0.0, span > 0 ? (temp - range.min) / span : 0.5))
        return depthMax * (1.0 - normalized)
    }


    // MARK: - AI Section (항상 표시)

    private var aiSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            HStack {
                Image(systemName: "chart.bar.doc.horizontal")
                    .foregroundColor(modeColor)
                Text("log.ai.section_title".localized)
                    .font(DiveTypography.Phone.sectionTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
            }
            .padding(.horizontal, DiveSpacing.xs)

            // 매칭된 리포트가 있으면 결과 카드, 없으면 생성 버튼
            if let matchedReport = report ?? viewModel.report(for: log) {
                NavigationLink {
                    DiveReportDetailView(report: matchedReport, depthUnit: viewModel.settings.depthUnit,
                                         timeZone: log.displayTimeZone)
                } label: {
                    aiReportCard(matchedReport)
                }
                .buttonStyle(.plain)
            } else if viewModel.isReportEligible(log) {   // 프리다이브 상세에는 이 섹션이 없다(스쿠버 전용 엔진)
                generateReportButton
            } else {
                // v2.1 (2026-09-22, 전체 점검 — 데이터 손실): 보관 윈도우(최신 50개 스쿠버 로그) 밖의 로그. 전에는 여기서도
                //   생성 버튼을 보였고, 누르면 새 리포트가 날짜와 무관하게 맨 앞에 들어가 **다른 다이브의 리포트**가 로컬과
                //   iCloud에서 지워졌다. 만들어도 날짜순 캡이 바로 축출하므로 버튼 대신 이유를 보인다.
                reportOutsideWindowNote
            }
        }
    }

    private var reportOutsideWindowNote: some View {
        HStack(alignment: .top, spacing: DiveSpacing.md) {
            Image(systemName: "archivebox")
                .font(DiveTypography.Phone.secondaryValue)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
            Text(String(format: "log.ai.outside_window".localized, iPhoneDiveViewModel.reportCap))
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .glassCard()
    }

    /// v1.2 (2026-06 실사용 잔여): 만료 read-only 티어 — 만료 상태에서 '새 AI 생성' 탭 시 페이월 시트로 라우팅.
    @State private var showExpiredPaywall = false

    private var generateReportButton: some View {
        Button {
            // v1.2 (2026-06 실사용 잔여): .expired는 생성 대신 페이월 라우팅 (뷰모델에도 동일 가드).
            // v2.2 (2026-09-27, §13): 권한 게이트 — 구매 이력 없는 기본 보관함 사용자도 같은 페이월로(.expired만 보던 비교는 빠뜨렸다).
            if !SubscriptionManager.shared.allows(.aiReportGeneration) {
                showExpiredPaywall = true
            } else {
                viewModel.generateReport(from: log)
            }
        } label: {
            HStack(spacing: DiveSpacing.md) {
                if viewModel.generatingReportLogIDs.contains(log.id) {
                    ProgressView()
                        .tint(modeColor)
                        .frame(width: 44, height: 44)
                } else {
                    ZStack {
                        Circle()
                            .fill(modeColor.opacity(0.15))
                            .frame(width: 44, height: 44)
                        Image(systemName: "doc.text.magnifyingglass")
                            .font(DiveTypography.Phone.secondaryValue)
                            .foregroundColor(modeColor)
                    }
                }

                VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                    Text(viewModel.generatingReportLogIDs.contains(log.id) ? "report.analyzing".localized : "log.ai.generate".localized)
                        .font(DiveTypography.Phone.cardTitle)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                    Text("log.ai.generate_desc".localized)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                        .lineLimit(2)
                }

                Spacer()

                if !viewModel.generatingReportLogIDs.contains(log.id) {
                    Image(systemName: "chevron.right")
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                }
            }
            .padding(DiveSpacing.lg)
            .background(DiveColors.iphoneCard)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous))
            .overlay(
                // Datum(2026-09-28 리뷰): AI 카드처럼 테두리 없이 톤으로 분리(DatumStatusInk). 플래그 OFF는 종전 모드 색 30 %.
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous)
                    .stroke(DatumStatusInk.generateReportBorder(mode, datum: UIRenewal.datumSurfaces), lineWidth: 1)
            )
        }
        .disabled(viewModel.generatingReportLogIDs.contains(log.id))
        // v1.2 (2026-06 실사용 잔여): 만료 시 닫을 수 있는 페이월 시트 (onClose 주입 = 시트 모드)
        .sheet(isPresented: $showExpiredPaywall) {
            PaywallView(subscriptionManager: SubscriptionManager.shared,
                        onClose: { showExpiredPaywall = false })
        }
    }

    // MARK: - AI Report Card (기존 리포트 표시)

    private func aiReportCard(_ report: DiveReport) -> some View {
        // P1-4: 합성 리포트 점수 숨김 — 점수 원 대신 summary-only 아이콘.
        let hideScore = DiveReportPolicy.isSynthetic(report)   // P1 재검증: 정책 단일 소스, 무플래그
        return HStack(spacing: DiveSpacing.md) {
            // 점수 원
            if hideScore {
                Image(systemName: "doc.plaintext")
                    .font(DiveTypography.Phone.primaryValue)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .frame(width: 48, height: 48)
            } else {
            ZStack {
                Circle()
                    .stroke(DiveColors.iphoneCardBorder, lineWidth: 3)  // v3.5: gray→semantic
                    .frame(width: 48, height: 48)
                Circle()
                    .trim(from: 0, to: CGFloat(report.diveScore) / 100)
                    .stroke(DiveColors.scoreColor(for: report.diveScore), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .frame(width: 48, height: 48)
                    .rotationEffect(.degrees(-90))
                Text("\(report.diveScore)")
                    .font(DiveTypography.Phone.secondaryValue)
                    .foregroundColor(DiveColors.scoreColor(for: report.diveScore))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
            }
            // v2.1 (2026-09-23, 오너 지시): 링 아래 등급 기호(●▲◆✕)를 뺀다 — 숫자가 등급의 근거이고, VoiceOver 라벨이
            //   등급 문구를 읽는다(아래 accessibilityLabel). v2.0 감사가 요구한 '색 말고 다른 채널'은 그 둘이 맡는다.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(String(format: "a11y.dive_score".localized, report.diveScore)
                                     + ", " + DiveScoreLabel.label(for: report.diveScore)))
            }

            VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                // P1-4: 합성이면 점수 문구 대신 리포트 제목 + 출처 라벨.
                Text(hideScore ? "report.title".localized
                               : String(format: "log.ai.dive_score".localized, report.diveScore))
                    .font(DiveTypography.Phone.cardTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                if hideScore {
                    // v2.1 (2026-09-22, 전체 점검): 이 안내가 합성 카드의 유일한 본문이 됐다(생성 요약 제거). 두 줄 제한이면
                    //   영어 기준 ~3줄 분량이 '…표시하지 않…'에서 잘려, 무엇이 빠졌는지가 사라진다 — 전문을 보인다.
                    Text("provenance.synthetic_report".localized)
                        .font(DiveTypography.Phone.microLabel)
                        .foregroundColor(DiveColors.iphoneLabelTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // v2.1 (2026-09-22, 전체 점검): 합성 리포트의 생성 요약은 그리지 않는다(DiveReportPolicy 헤더 계약).
                //   종전에는 점수·스트레스만 숨기고 이 줄은 그대로 찍어, "측정 프로파일이 없어 표시하지 않습니다" 바로
                //   아래에 사인파 프로파일·난수 심박에서 나온 판정("매우 안정적인 다이빙" 등)이 다이버 자신의 다이빙으로 읽혔다.
                if let summary = LogDetailAICardText.summaryLine(report) {
                    Text(summary)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                        .lineLimit(2)
                }

                if !report.stressZones.isEmpty && !hideScore {   // P1-4: 합성 stress 숨김
                    HStack(spacing: DiveSpacing.xs) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.statAmber)
                        Text(String(format: "log.ai.stress_zones".localized, report.stressZones.count))
                            .font(DiveTypography.Phone.caption)
                            .foregroundColor(DiveColors.statAmber)
                    }
                }
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelTertiary)
        }
        .padding(DiveSpacing.lg)
        .background(DiveColors.iphoneCard)
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous))
        // Datum(2026-09-28): 점수색 테두리는 걷는다 — 점수 링이 점수를 말하고, Datum 카드는 톤으로 분리된다(DatumStatusInk).
        .overlay(
            RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous)
                .stroke(DatumStatusInk.aiCardBorder(hideScore: hideScore, score: report.diveScore,
                                                    datum: UIRenewal.datumSurfaces), lineWidth: 1)
        )
    }

    // MARK: - Details Section (모드별 분기)

    @ViewBuilder
    private var detailsSection: some View {
        scubaDetailsSection
    }

    // MARK: Scuba Details

    private var scubaDetailsSection: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.md) {
            HStack {
                Image(systemName: "list.bullet.rectangle.portrait")
                    .foregroundColor(modeColor)
                Text("log.details".localized)
                    .font(DiveTypography.Phone.sectionTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
            }
            .padding(.horizontal, DiveSpacing.xs)

            // Depth/time 카드
            // Phase 3 (§C-5): 최대수심·다이빙 시간은 Overview 헤더 1곳만 — 중복 행 제거(평균 수심·모드는 유지).
            VStack(spacing: 0) {
                if !UIRenewal.phase3Provenance {
                    DetailRow(title: "log.max_depth".localized, value: UnitConversion.formatDepth(log.maxDepth, unit: viewModel.settings.depthUnit))
                    sectionDivider
                }
                DetailRow(title: "log.avg_depth".localized, value: UnitConversion.formatDepth(log.avgDepth, unit: viewModel.settings.depthUnit))
                sectionDivider
                if !UIRenewal.phase3Provenance {
                    DetailRow(title: "log.dive_time".localized, value: formatDuration(log.duration))
                    sectionDivider
                }
                DetailRow(title: "log.dive_mode".localized, value: log.diveMode?.localizedName ?? DiveMode.scuba.localizedName)
            }
            .background(DiveColors.iphoneCard)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous)
                    .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
            )

            // 가스 카드
            HStack {
                Image(systemName: "flame.fill")
                    .foregroundColor(DiveColors.statAmber)
                Text("log.gas".localized)
                    .font(DiveTypography.Phone.sectionTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
            }
            .padding(.horizontal, DiveSpacing.xs)
            .padding(.top, DiveSpacing.sm)

            VStack(spacing: 0) {
                // v1.1.2 (2026-06 audit P2): rawValue는 한국어("공기"/"나이트록스") — 비한국어 사용자에게
                //   원시 한글이 노출됐다. 현지화된 localizedName 사용.
                DetailRow(title: "log.tank".localized, value: String(format: "%.0fL %@", log.tankConfig.volumeLiters, log.tankConfig.tankType.localizedName))
                sectionDivider
                DetailRow(title: "log.start_pressure".localized, value: String(format: "%.0f bar", log.startBar))
                sectionDivider
                // Phase 3 (§F-3): 종료압·소모량은 상시 추정 필드 — 추정 태그(표시 전용, 경보 미사용).
                // v2.0 (오너 결정): 다이버가 SPG 값을 직접 입력했으면 더 이상 추정이 아니다 → 태그를 뗀다.
                //   입력하지 않은 로그에는 태그가 그대로 남는다(트랜스미터가 없다는 사실은 변하지 않는다).
                // v2.0.1 (감사 3라운드, F033/F067/F082): 이 태그가 `UIRenewal.phase3Provenance`에 묶여 있었고
                //   그 플래그는 (당시) Release에서 false였다 — **출시 빌드에서는 한 번도 태그가 붙지 않았다.**
                //   워치의 종료압은 30 bar 바닥 클램프·18 L/min 고정 폴백이 섞인 추정인데, 바로 위의
                //   시작 압력(설정값)과 똑같은 모양으로 찍혀 실측처럼 읽혔다. 태그는 사실(트랜스미터 없음)이라
                //   IA 개편 플래그와 무관하게 상시 표시한다 — 공유 카드(DiveLogShareCard)가 이미 무플래그다.
                //   (당시에는 phase3Provenance 자체를 켜지 않았다. v2.1에서 Release ON이 됐지만 이 태그는 여전히 무플래그다.)
                //   SAC 행은 라벨 `log.avg_sac`가 14개 로케일 전부 "(est.)"류를 이미 담고 있어 태그를 달면
                //   Release에서 '추정'이 두 번 찍힌다 → SAC 행은 라벨이 헤지를 맡는다.
                let gasEstimated = log.pressureUserEntered != true
                // v2.0.1 (감사 3라운드, F079 후속): '모름'(센티넬 0)을 값처럼 찍지 않는다 — 판정은 DiveLogGasDisplay 한 곳.
                DetailRow(title: "log.end_pressure".localized, value: DiveLogGasDisplay.endPressureText(log),
                          estimatedTag: gasEstimated)
                sectionDivider
                DetailRow(title: "log.gas_used".localized, value: DiveLogGasDisplay.gasUsedText(log),
                          estimatedTag: gasEstimated)
                sectionDivider
                DetailRow(title: "log.avg_sac".localized, value: DiveLogGasDisplay.averageSACText(log))
            }
            .background(DiveColors.iphoneCard)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous)
                    .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
            )

            // 감압/안전 설정 카드
            HStack {
                Image(systemName: "shield.lefthalf.filled")
                    .foregroundColor(modeColor)
                Text("log.safety".localized)
                    .font(DiveTypography.Phone.sectionTitle)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
            }
            .padding(.horizontal, DiveSpacing.xs)
            .padding(.top, DiveSpacing.sm)

            VStack(spacing: 0) {
                // 다이브 시점에 기록된 값 우선 — 없으면(옛 로그) 현재 설정이 아닌 "—"로 표시(오표시 방지).
                DetailRow(title: "GF Low/High",
                          value: (log.gfLow != nil && log.gfHigh != nil) ? "\(log.gfLow!)/\(log.gfHigh!)" : "—")
                sectionDivider
                // 감압 여부: 기록값 우선, 옛 로그는 maxDepth>30 추정 폴백
                // 비행금지 시간은 전용 noFlySection이 단독 소유 — 여기서 중복 표기하지 않음(데이터 불일치 오인 방지).
                DetailRow(title: "log.decompression".localized,
                          value: (log.decoRequired ?? (log.maxDepth > 30)) ? "log.yes".localized : "log.no".localized)
                // v2.2 (lane B): 산소 노출(CNS%·OTU) — 워치 기록, 없으면 프로파일 계산값('계산값' 태그). 판정은 LogOxygenExposure.
                sectionDivider
                LogOxygenExposureRows(log: log)
            }
            .background(DiveColors.iphoneCard)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous)
                    .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
            )
        }
    }

    private var sectionDivider: some View {
        Rectangle()
            .fill(DiveColors.iphoneDivider)
            .frame(height: 0.5)
            .padding(.leading, DiveSpacing.lg)
    }

    // MARK: - Helpers

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds) / 60
        let secs = Int(seconds) % 60
        return String(format: "%d%@ %d%@", minutes, "unit.minute".localized, secs, "unit.second".localized)
    }

    /// v2.0.2 (디자인 검토): 헤더의 세션 시간 — 1분 이상이면 분만(리스트 행과 같은 단위), 미만이면 초.
    private func formatSessionDuration(_ seconds: TimeInterval) -> String {
        DiveLogDurationFormat.session(seconds)
    }

    /// v2.0: 프리다이브 세션/서브잠수의 시각 표기(시:분) — 절대 시각 실측 표시용.
    /// 2.2 (lane timezone): 세션의 시간대(다이브 현지)로 — 헤더 시각과 서브잠수 시각이 같은 시계를 쓴다.
    private func timeOfDay(_ date: Date) -> String {
        DiveLocalTime.dateTime(date, date: .omitted, time: .shortened, in: log.displayTimeZone)
    }

    private func generateDepthProfile(at index: Int) -> Double {
        let progress = Double(index) / 9.0
        if progress < 0.2 {
            return log.maxDepth * (progress / 0.2)
        } else if progress < 0.8 {
            return log.maxDepth * (0.9 + sin(progress * 10) * 0.1)
        } else {
            return log.maxDepth * (1.0 - ((progress - 0.8) / 0.2))
        }
    }
}

// MARK: - v2.1 (2026-09-22, 전체 점검) — 로그 상세·공유 카드의 순수 판정

/// 로그 한 건의 '히어로' 값 — 상세 헤더와 공유 카드(DiveLogShareCard)가 **같은 규칙**을 쓴다.
///
/// 워치 `DiveLogRecord.freediveUsesDepth` / `freediveHeadlineText`와 같은 판정이다. 종전에는 두 화면 모두
/// `maxDepth > 0.05`만 봤다. Ultra는 풀에서도 DYN/DNF 수심을 잡으므로(`sessionMaxDepth`) 부수 수심 1–2 m가
/// 폰에 도착하고, 75 m 다이내믹이 '최대 수심 1.8 m'로 헤더와 공유 포스터의 가장 큰 숫자가 됐다(포스터에는
/// 거리가 아예 없었다). 같은 파일의 세션 요약·표는 이미 DYN/DNF 수심을 빼고 있었다.
enum LogHeadline: Equatable {
    case maxDepth(meters: Double)
    /// 최장 **실측** 거리(랩 × 풀 길이) — 기록 당시 풀 단위(야드 풀이면 yd)로 되돌린 정수.
    case distance(value: Int, unitSymbol: String)
    case longestHold(seconds: TimeInterval)
    case diveCount(Int)
    case none

    /// 수심이 이 로그의 값인가 — 워치 `freediveUsesDepth`와 동일(태그 우선, 태그 없는 구 로그는 수심 유무).
    static func usesDepth(_ log: DiveLog) -> Bool {
        guard (log.diveMode ?? .scuba) == .freedive else { return true }
        let tag = log.freediveDiscipline ?? ""
        if tag == "STA" || tag == "DYN" || tag == "DNF" { return false }
        if ["CWT", "CWTB", "FIM"].contains(tag) { return true }
        return log.maxDepth > 0.05
    }

    static func resolve(_ log: DiveLog) -> LogHeadline {
        guard (log.diveMode ?? .scuba) == .freedive else {
            return log.maxDepth > 0.05 ? .maxDepth(meters: log.maxDepth) : .none
        }
        let subs = log.freediveSubDives ?? []
        let tag = log.freediveDiscipline ?? ""
        if usesDepth(log), log.maxDepth > 0.05 { return .maxDepth(meters: log.maxDepth) }
        if tag == "STA" {
            if let longest = subs.map(\.duration).max(), longest > 0 { return .longestHold(seconds: longest) }
            return .diveCount(subs.count)
        }
        if let best = longestMeasuredDistance(subs) {
            return .distance(value: best.value, unitSymbol: best.unitSymbol)
        }
        return .diveCount(subs.count)
    }

    /// 헤더·공유 카드 라벨 키. `.none`은 칸을 그리지 않는다.
    var titleKey: String? {
        switch self {
        case .maxDepth: return "log.max_depth"
        case .distance: return "freedive.stat.longest_distance"
        case .longestHold: return "freedive.stat.longest_static"
        case .diveCount: return "freedive.stat.dives"
        case .none: return nil
        }
    }

    /// 랩 기록(lapCount > 0)이 있는 서브잠수 중 최장 거리. 구버전 '목표값'(lapCount 없음)은 실측이 아니라 제외한다.
    static func longestMeasuredDistance(_ subs: [FreediveSubDive]) -> (value: Int, unitSymbol: String)? {
        let measured = subs.filter { ($0.lapCount ?? 0) > 0 && ($0.distance ?? 0) > 0 }
        guard let best = measured.max(by: { ($0.distance ?? 0) < ($1.distance ?? 0) }),
              let meters = best.distance else { return nil }
        return (inPoolUnit(meters, best), poolUnitSymbol(best))
    }

    /// v1.1.7: DYN/DNF 거리는 기록 당시 풀 단위로 — 저장은 항상 m, 다이버가 센 숫자는 랩 × 풀 길이다.
    static func poolUnitSymbol(_ sub: FreediveSubDive) -> String { (sub.poolIsYards ?? false) ? "yd" : "m" }
    static func inPoolUnit(_ meters: Double, _ sub: FreediveSubDive) -> Int {
        Int((((sub.poolIsYards ?? false) ? meters / 0.9144 : meters)).rounded())
    }
}

/// 프리다이브 세션 표의 열 구성.
enum FreediveSessionTable {
    static let holdKey = "freedive.col.hold"

    /// 메인 열 헤더 키 — 행 값의 우선순위(거리 > 수심 > 정지)와 일치시켜 DYN에서 수심이 함께 기록돼도
    ///   헤더와 값이 어긋나지 않게. (v2.1: DiveLogDetailView에서 옮긴 판정 — 규칙 불변.)
    static func headerKey(subs: [FreediveSubDive], tag: String) -> String {
        let isDynamicTag = tag == "DYN" || tag == "DNF"
        if subs.contains(where: { ($0.lapCount ?? 0) > 0 }) { return "freedive.col.distance" }   // v2.0: 실측 거리
        if subs.contains(where: { ($0.distance ?? 0) > 0 && ($0.lapCount ?? 0) == 0 }) {
            return "freedive.col.target"                                                      // 구버전 목표값
        }
        if isDynamicTag { return "freedive.col.distance" }                  // v2.0: 랩 미입력 DYN/DNF → 거리 "—"
        if subs.contains(where: { $0.maxDepth > 0.01 }) { return "freedive.col.depth" }
        return holdKey
    }

    /// v2.1: 헤더가 '정지'면 메인 열이 정지 시간을 싣는다 — 종전에는 모든 행이 "—"였다.
    static func mainColumnCarriesHold(headerKey: String) -> Bool { headerKey == holdKey }

    /// v2.1: 메인 열이 정지 시간을 실으면 '시간' 열은 같은 값의 사본이다 — 그리지 않는다.
    static func showsTimeColumn(headerKey: String) -> Bool { !mainColumnCarriesHold(headerKey: headerKey) }
}

/// 로그 상세 수심 차트의 데이터 출처.
enum LogProfileSource {
    /// 차트에 올리는 점 상한 — DiveAnalysisEngine.buildDepthProfile과 같은 500.
    static let maxPoints = 500
    /// 공유 카드(ShareCardDepthProfile)와 같은 경계 — 5샘플 미만은 곡선이 사실상 보간이라 실측 차트로 그리지 않는다.
    static let minimumRouteSamples = 5

    /// 리포트의 실측 프로필이 있으면 그것(수온 포함), 없으면 로그의 1 Hz routeSamples(t·depth — 수온 없음).
    ///   routeSamples는 3600을 넘으면 워치가 솎으므로 **각 샘플의 t**로 놓는다(인덱스가 아니다).
    static func points(reportProfile: [DepthProfilePoint]?, routeSamples: [DiveRouteSample]?) -> [DepthProfilePoint]? {
        if let reportProfile, !reportProfile.isEmpty { return reportProfile }
        guard let samples = routeSamples, samples.count >= minimumRouteSamples else { return nil }
        // 올림 간격 — 내림(`count / maxPoints`)이면 999개가 999점, 5400개가 541점이 되어 상한이 지켜지지 않는다.
        let step = max(1, Int((Double(samples.count) / Double(maxPoints)).rounded(.up)))
        var out: [DepthProfilePoint] = []
        out.reserveCapacity(samples.count / step + 2)
        for i in stride(from: 0, to: samples.count, by: step) {
            let s = samples[i]
            out.append(DepthProfilePoint(t: s.t, depth: s.depth, temp: nil, hr: nil))
        }
        // 마지막 샘플은 반드시 포함 — 빠지면 곡선이 다이브 끝에 닿지 못한다.
        if let last = samples.last, out.last?.t != last.t {
            out.append(DepthProfilePoint(t: last.t, depth: last.depth, temp: nil, hr: nil))
        }
        return out
    }

    /// 수온 범례·우측 축은 **실제로 그려지는 수온 선**이 있을 때만 — 프로필이 없으면 거짓이다.
    static func hasPlottableTemperature(profile: [DepthProfilePoint]?, logHasTemperature: Bool) -> Bool {
        guard logHasTemperature, let profile, !profile.isEmpty else { return false }
        return profile.contains { $0.temp != nil }
    }
}

/// 편집 시트에서 적은 버디·메모의 표시 판정 — 공백뿐이면 없는 것으로 본다.
enum LogNotesDisplay {
    static func buddy(_ log: DiveLog) -> String? { trimmed(log.buddy) }
    static func note(_ log: DiveLog) -> String? { trimmed(log.note) }
    static func isVisible(_ log: DiveLog) -> Bool { buddy(log) != nil || note(log) != nil }
    /// 메모가 있으면 '메모', 버디만 있으면 '버디' — 버디 한 줄 위에 '메모' 제목이 서지 않게.
    static func sectionTitleKey(_ log: DiveLog) -> String { note(log) != nil ? "log.notes" : "log.buddy" }

    private static func trimmed(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}

/// 로그 상세 AI 카드의 본문 줄.
enum LogDetailAICardText {
    /// 합성 리포트(실측 프로파일 없음)의 생성 요약은 어떤 화면에도 그리지 않는다 — DiveReportPolicy 헤더 계약.
    ///   DiveReportCardView·DiveReportDetailView는 이미 지키고 있었고, 이 카드만 찍고 있었다.
    static func summaryLine(_ report: DiveReport) -> String? {
        DiveReportPolicy.isSynthetic(report) ? nil : report.localizedSummary
    }
}

/// 흰 글자를 올리는 채움 — 양 모드 동일한 AA 딥 톤(DiveColors.accentProminent와 같은 원칙).
///   적응형 토큰(temperature·statEmerald·statRose·DiveMode.primaryColor)은 다크 모드에서 밝은 값으로 바뀌어
///   흰 글자 대비가 1.8–2.3:1로 떨어졌다. 라이트 값을 그대로 고정해 라이트 모드 모습은 유지한다.
enum DetailFillTokens {
    /// #0D6B9E — temperature 라이트 값(흰 글자 5.8:1)
    static let temperatureChip = Color(red: 0x0D / 255.0, green: 0x6B / 255.0, blue: 0x9E / 255.0)
    /// #187A4B — statEmerald 라이트 값(흰 글자 5.3:1)
    static let entryTag = Color(red: 0x18 / 255.0, green: 0x7A / 255.0, blue: 0x4B / 255.0)
    /// #B21E27 — statRose 라이트 값(흰 글자 6.8:1)
    static let exitTag = Color(red: 0xB2 / 255.0, green: 0x1E / 255.0, blue: 0x27 / 255.0)
    /// 스쿠버 #2563EB(primaryColor 라이트 값, 5.2:1). 프리다이브는 라이트 #D46F11도 흰 글자 3.4:1이라
    ///   한 단계 깊은 오렌지 #B45309(5.0:1)를 쓴다.
    static func modeBadge(_ mode: DiveMode) -> Color {
        switch mode {
        case .scuba: return Color(red: 0x25 / 255.0, green: 0x63 / 255.0, blue: 0xEB / 255.0)
        case .freedive: return Color(red: 0xB4 / 255.0, green: 0x53 / 255.0, blue: 0x09 / 255.0)
        }
    }
}

// MARK: - Dive Point Map View (입수/출수 포인트 지도)

struct DivePointMapView: View {
    let entryPoint: DiveCoordinate?
    let exitPoint: DiveCoordinate?
    let waterTemp: Double?
    var locationName: String? = nil
    var enableAppleMapsTap: Bool = true
    var temperatureUnit: TemperatureUnit = .celsius  // v5 r (2026-05-29): 지도 핀 수온 단위

    private func openInAppleMaps() {
        var items: [MKMapItem] = []
        if let entry = entryPoint {
            let item = MKMapItem(placemark: MKPlacemark(coordinate:
                CLLocationCoordinate2D(latitude: entry.latitude, longitude: entry.longitude)))
            item.name = "log.entry".localized + (locationName.map { " · \($0)" } ?? "")
            items.append(item)
        }
        if let exit = exitPoint {
            let item = MKMapItem(placemark: MKPlacemark(coordinate:
                CLLocationCoordinate2D(latitude: exit.latitude, longitude: exit.longitude)))
            item.name = "log.exit".localized
            items.append(item)
        }
        guard !items.isEmpty else { return }
        MKMapItem.openMaps(with: items, launchOptions: [
            MKLaunchOptionsMapTypeKey: NSNumber(value: MKMapType.hybrid.rawValue)
        ])
    }

    private var centerCoordinate: CLLocationCoordinate2D {
        if let entry = entryPoint, let exit = exitPoint {
            return CLLocationCoordinate2D(
                latitude: (entry.latitude + exit.latitude) / 2,
                longitude: (entry.longitude + exit.longitude) / 2
            )
        } else if let entry = entryPoint {
            return CLLocationCoordinate2D(latitude: entry.latitude, longitude: entry.longitude)
        } else if let exit = exitPoint {
            return CLLocationCoordinate2D(latitude: exit.latitude, longitude: exit.longitude)
        }
        return CLLocationCoordinate2D(latitude: 33.45, longitude: 126.56) // 기본: 제주도
    }

    /// 두 포인트가 모두 보이도록 지도 영역 자동 계산
    private var span: MKCoordinateSpan {
        if let entry = entryPoint, let exit = exitPoint {
            let latDelta = abs(entry.latitude - exit.latitude) * 2.5
            let lonDelta = abs(entry.longitude - exit.longitude) * 2.5
            return MKCoordinateSpan(
                latitudeDelta: max(latDelta, 0.003),
                longitudeDelta: max(lonDelta, 0.003)
            )
        }
        return MKCoordinateSpan(latitudeDelta: 0.005, longitudeDelta: 0.005)
    }

    private var polylineCoordinates: [CLLocationCoordinate2D]? {
        guard let entry = entryPoint, let exit = exitPoint else { return nil }
        return [
            CLLocationCoordinate2D(latitude: entry.latitude, longitude: entry.longitude),
            CLLocationCoordinate2D(latitude: exit.latitude, longitude: exit.longitude)
        ]
    }

    private var annotations: [DiveMapAnnotation] {
        var items: [DiveMapAnnotation] = []
        if let entry = entryPoint {
            items.append(DiveMapAnnotation(
                id: "entry",
                coordinate: CLLocationCoordinate2D(latitude: entry.latitude, longitude: entry.longitude),
                type: .entry,
                temp: waterTemp
            ))
        }
        if let exit = exitPoint {
            items.append(DiveMapAnnotation(
                id: "exit",
                coordinate: CLLocationCoordinate2D(latitude: exit.latitude, longitude: exit.longitude),
                type: .exit,
                temp: nil
            ))
        }
        return items
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Map(initialPosition: .region(MKCoordinateRegion(
                center: centerCoordinate,
                span: span
            ))) {
                // 입수→출수 연결선
                if let coords = polylineCoordinates {
                    MapPolyline(coordinates: coords)
                        .stroke(DiveColors.statCyan.opacity(0.85), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [6, 4]))
                }
                ForEach(annotations) { item in
                    Annotation("", coordinate: item.coordinate) {
                        VStack(spacing: 2) {
                            // 수온 표시 (입수 포인트에만)
                            if let temp = item.temp {
                                // v2.1 (2026-09-22, 전체 점검): 흰 글자 밑은 고정 딥 톤 — DiveColors.temperature는 다크에서
                                //   #59BFFF(흰 글자 2.0:1)로 밝아져 수온이 사실상 보이지 않았다.
                                Text(UnitConversion.formatTemp(temp, unit: temperatureUnit, fractionDigits: 0))
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(DetailFillTokens.temperatureChip)
                                    .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusMicro))
                            }

                            // 마커 (입수: statEmerald, 출수: statRose) — 전 화면 입/출수 색 통일
                            Image(systemName: item.type == .entry ? "arrow.down.circle.fill" : "arrow.up.circle.fill")
                                .font(.system(size: 24))
                                .foregroundColor(item.type == .entry ? DiveColors.statEmerald : DiveColors.statRose)
                                .background(Circle().fill(.white).frame(width: 18, height: 18))

                            // v2.1 (2026-09-22, 전체 점검): 흰 글자 태그는 불투명 딥 톤 — statEmerald/statRose의 다크 값
                            //   (#42D384 1.9:1)과 0.85 투명도(지도 이미지가 비쳐 대비를 보장할 수 없다)를 걷어낸다.
                            Text(item.type == .entry ? "log.entry".localized : "log.exit".localized)
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(item.type == .entry ? DetailFillTokens.entryTag : DetailFillTokens.exitTag)
                                .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusMicro))
                        }
                    }
                }
            }
            .allowsHitTesting(!enableAppleMapsTap)

            if enableAppleMapsTap {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.right.square.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text("route.open_in_maps".localized)
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.55))
                .clipShape(Capsule())
                .padding(8)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard enableAppleMapsTap else { return }
            openInAppleMaps()
        }
        // v1.2 (2026-06 정밀): bare .onTapGesture는 VoiceOver에 버튼으로 노출되지 않음.
        // 탭이 활성화된 경우(enableAppleMapsTap)에만 단일 버튼 요소 + 레이블 부여.
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(enableAppleMapsTap ? .isButton : [])
        .accessibilityLabel(enableAppleMapsTap ? Text("route.open_in_maps".localized) : Text(""))
    }
}

struct DiveMapAnnotation: Identifiable {
    let id: String
    let coordinate: CLLocationCoordinate2D
    let type: PointType
    let temp: Double?

    enum PointType {
        case entry, exit
    }
}

// MARK: - Supporting Views

struct StatItem: View {
    let title: String
    let value: String
    var emphasized: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.xs) {
            Text(title)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
            Text(value)
                .font(emphasized ? DiveTypography.Phone.metricNumber : DiveTypography.Phone.cardTitle)
                .foregroundColor(DiveColors.iphoneLabelPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}

struct DetailRow: View {
    let title: String
    let value: String
    /// Phase 3 (§F-3): 상시 추정 필드(endBar·소모량)의 "추정" 태그 — 기본 false(기존 호출부 불변).
    /// v2.0.1 (감사 3라운드): 태그와 VoiceOver 라벨은 **같은 Bool 하나**에서 나온다 — 화면에만 '추정'이
    ///   찍히고 VoiceOver는 실측처럼 읽는 분기가 생기지 않게 한다(DataProvenanceTests가 고정).
    var estimatedTag: Bool = false

    var body: some View {
        HStack {
            Text(title)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelPrimary)
            if estimatedTag {
                Text("provenance.estimated_tag".localized)
                    .font(DiveTypography.Phone.microLabel)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .padding(.horizontal, DiveSpacing.xs + 2)
                    .padding(.vertical, 2)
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
        .accessibilityLabel(Text(estimatedTag ? "\(title), \("provenance.estimated_tag".localized)" : title))
        .accessibilityValue(Text(value))
    }
}

// MARK: - Route Insights Grid

struct RouteInsightsGrid: View {
    let metrics: DiveRouteMetrics
    let pathLength: Double
    /// v2.0 (감사): 경로 길이를 표시 단위로 렌더하기 위해 필요. 이 뷰는 viewModel을 갖지 않는다.
    var depthUnit: DepthUnit = .meters

    // v2.1 (2026-09-22, 전체 점검): LazyVGrid → Grid. 카드 라벨이 줄바꿈을 허용하면서(RouteInsightCard) 한 행의
    //   두 카드 높이가 달라질 수 있다 — LazyVGrid는 셀을 행 높이로 늘리지 않지만 Grid는 늘린다(maxHeight .infinity).
    var body: some View {
        Grid(horizontalSpacing: DiveSpacing.sm, verticalSpacing: DiveSpacing.sm) {
            GridRow {
                speedCard
                activityCard
            }
            GridRow {
                patternCard
                driftOrPathLengthCard
            }
        }
    }

    private var speedCard: some View {
        // 평균 이동속도
        RouteInsightCard(
            icon: "speedometer",
            tint: DiveColors.statCyan,
            label: "route.metric.avg_speed".localized,
            // v2.0 (2026-09, 전체 감사): m/s가 하드코딩돼, 같은 그리드의 경로 길이만 ft로 나왔다.
            //   길이 단위만 사용자 설정을 따르게 한다(시간 축은 초 그대로 — 크기가 비교 가능하다).
            value: UnitConversion.decimal(
                depthUnit == .feet ? UnitConversion.depthInFeet(fromMeters: metrics.avgSpeedMps)
                                   : metrics.avgSpeedMps,
                fractionDigits: 2),
            unit: "\(depthUnit.symbol)/s",
            subtitle: speedClass(metrics.avgSpeedMps)
        )
    }

    private var activityCard: some View {
        // 다이빙 활동량
        RouteInsightCard(
            icon: "figure.pool.swim",
            tint: DiveColors.statCyan,
            label: "route.metric.activity".localized,
            value: "\(Int((metrics.activityLevel * 100).rounded()))",
            unit: "%",
            subtitle: activityClass(metrics.activityLevel)
        )
    }

    private var patternCard: some View {
        // 탐색 패턴
        RouteInsightCard(
            icon: patternIcon(metrics.patternType),
            tint: DiveColors.statCyan,
            label: "route.metric.pattern".localized,
            value: metrics.patternType.localizedName,
            unit: "",
            // v2.0 (감사): %.1f는 C 로케일 고정 — 형제 카드(:1652 avgSpeed)는 이미 UnitConversion.decimal을 쓴다.
            subtitle: "\("route.metric.tortuosity".localized) \(UnitConversion.decimal(metrics.tortuosity, fractionDigits: 1))"
        )
    }

    @ViewBuilder
    private var driftOrPathLengthCard: some View {
        // 추정 조류 (값 있을 때만, 없으면 경로 길이 카드로 대체)
        if let bearing = metrics.currentDriftBearing,
           let drift = metrics.currentDriftMps {
            RouteInsightCard(
                icon: "arrow.up.circle",
                tint: DiveColors.statCyan,
                label: "route.metric.drift".localized,
                // v2.0 (감사): 위와 같은 이유 — 조류도 사용자 길이 단위.
                value: UnitConversion.decimal(
                    depthUnit == .feet ? UnitConversion.depthInFeet(fromMeters: drift) : drift,
                    fractionDigits: 2),
                unit: "\(depthUnit.symbol)/s",
                subtitle: bearingString(bearing),
                rotation: bearing
            )
        } else {
            RouteInsightCard(
                icon: "ruler",
                tint: DiveColors.statCyan,
                label: "route.metric.path_length".localized,
                // v2.0 (감사): 미터 하드코딩이라 피트 사용자 화면에 최대수심 '98 ft' 옆 경로 길이만 '340 m'였다.
                //   앱에 별도 거리 단위 설정이 없으므로 수심 단위를 따른다(다른 거리 표기와 하나로 맞춤).
                value: UnitConversion.formatDepth(pathLength, unit: depthUnit,
                                                  fractionDigits: 0, withSymbol: false),
                unit: depthUnit.symbol,
                subtitle: nil
            )
        }
    }

    private func speedClass(_ v: Double) -> String {
        if v < 0.2 { return "route.speed_class.relaxed".localized }
        if v < 0.4 { return "route.speed_class.cruising".localized }
        return "route.speed_class.active".localized
    }

    private func activityClass(_ v: Double) -> String {
        if v < 0.25 { return "route.activity_class.low".localized }
        if v < 0.55 { return "route.activity_class.medium".localized }
        return "route.activity_class.high".localized
    }

    private func patternIcon(_ p: ExplorationPattern) -> String {
        switch p {
        case .straight:    return "arrow.right"
        case .loop:        return "arrow.triangle.2.circlepath"
        case .exploratory: return "scribble.variable"
        }
    }

    private func bearingString(_ deg: Double) -> String {
        let dirs = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        let idx = Int(((deg + 22.5) / 45.0).truncatingRemainder(dividingBy: 8))
        return "\(dirs[max(0, min(7, idx))]) (\(Int(deg.rounded()))°)"
    }
}

struct RouteInsightCard: View {
    let icon: String
    let tint: Color
    let label: String
    let value: String
    let unit: String
    let subtitle: String?
    var rotation: Double? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: DiveSpacing.xs) {
                Image(systemName: icon)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(tint)
                    .rotationEffect(.degrees(rotation ?? 0))
                // v2.1 (2026-09-22, 전체 점검): 한 줄 고정(scale factor 없음)이라 반폭 카드(375pt 폭에서 ~118pt)에서
                //   pt-BR 'COMPRIMENTO DO TR…', it 'LUNGHEZZA PERC…' 등으로 잘렸다. 줄바꿈을 허용하고 세로로 늘린다
                //   (Dynamic Type이 커져도 잘리지 않게 줄 수 제한도 두지 않는다). 행 높이는 Grid가 맞춘다.
                Text(label)
                    .font(DiveTypography.Phone.microLabel)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }

            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(DiveTypography.Phone.primaryValue)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if !unit.isEmpty {
                    Text(unit)
                        .font(DiveTypography.Phone.unitSmall)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                }
            }

            if let subtitle = subtitle {
                Text(subtitle)
                    .font(DiveTypography.Phone.microLabel)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        // v2.1: 같은 GridRow의 카드가 행 높이를 채운다(라벨이 두 줄인 옆 카드와 높이가 어긋나지 않게).
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .premiumCard(.compact)
    }
}

#Preview("스쿠버 로그") {
    NavigationStack {
        DiveLogDetailView(log: DiveLog(
            date: Date(),
            maxDepth: 22.4,
            avgDepth: 15.2,
            duration: 42 * 60,
            avgSAC: 18.6,
            startBar: 200,
            endBar: 60,
            tankConfig: TankConfig(),
            location: "제주도",
            totalDives: 62,
            entryPoint: DiveCoordinate(latitude: 33.2286, longitude: 126.5675),
            exitPoint: DiveCoordinate(latitude: 33.2290, longitude: 126.5680),
            waterTempMin: 18.5,
            waterTempMax: 22.3,
            waterTempAvg: 20.4,
            noFlyUntil: Date().addingTimeInterval(12 * 3600),
            diveMode: .scuba
        ), viewModel: iPhoneDiveViewModel())
    }
}

#Preview("프리다이빙 로그") {
    NavigationStack {
        DiveLogDetailView(log: DiveLog(
            date: Date(),
            maxDepth: 18.5,
            avgDepth: 12.0,
            duration: 2 * 60 + 35,
            avgSAC: 0,
            startBar: 0,
            endBar: 0,
            tankConfig: TankConfig(),
            location: "양양",
            totalDives: 15,
            waterTempMin: 19.0,
            waterTempMax: 22.0,
            waterTempAvg: 20.5,
            diveMode: .scuba
        ), viewModel: iPhoneDiveViewModel())
    }
}

// MARK: - Freedive 수심 프로파일 그래프 (v1.2)

/// 잠수 1회의 수심 프로파일(1Hz). 수면(0)을 위, 깊을수록 아래로 그려 다이브 컴퓨터 관용 표기.
private struct FreediveProfileChart: View {
    let samples: [Double]   // m, 1Hz (index = 초)
    let unit: DepthUnit
    let color: Color

    private struct Point: Identifiable { let id: Int; let t: Int; let depth: Double }

    private var points: [Point] {
        samples.enumerated().map { i, m in
            Point(id: i, t: i, depth: unit == .feet ? UnitConversion.depthInFeet(fromMeters: m) : m)
        }
    }

    var body: some View {
        Chart(points) { p in
            // -depth로 그려 깊을수록 아래(수면 0이 위).
            AreaMark(x: .value("t", p.t), yStart: .value("surface", 0.0), yEnd: .value("depth", -p.depth))
                .foregroundStyle(LinearGradient(colors: [color.opacity(0.35), color.opacity(0.04)],
                                                startPoint: .top, endPoint: .bottom))
                .interpolationMethod(.monotone)
            LineMark(x: .value("t", p.t), y: .value("depth", -p.depth))
                .foregroundStyle(color)
                .lineStyle(StrokeStyle(lineWidth: 2))
                .interpolationMethod(.monotone)
        }
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine().foregroundStyle(DiveColors.iphoneDivider)
                AxisValueLabel {
                    if let neg = value.as(Double.self) {
                        Text("\(Int((-neg).rounded()))")   // 음수축 → 양수 깊이 라벨
                            .font(DiveTypography.Phone.microLabel).foregroundColor(DiveColors.iphoneLabelTertiary)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisValueLabel {
                    if let s = value.as(Int.self) {
                        Text(String(format: "%d:%02d", s / 60, s % 60))
                            .font(DiveTypography.Phone.microLabel).foregroundColor(DiveColors.iphoneLabelTertiary)
                    }
                }
            }
        }
    }
}

// MARK: - Edit Dive Log Sheet (v1.1.2 2026-06)
//   다이브 후 자유기입 필드(위치명/메모/버디) 편집. deco/N2/no-fly·측정값은 불변 — 메타데이터만 수정.
struct EditDiveLogView: View {
    let log: DiveLog
    @ObservedObject var viewModel: iPhoneDiveViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var location: String
    @State private var note: String
    @State private var buddy: String
    // v2.0 (오너 결정): SPG에서 읽은 실제 압력. 트랜스미터가 없어 앱 값은 추정치이고, 종전에는
    //   다이버가 실제로 읽은 숫자를 적을 곳이 메모 칸밖에 없었다 — 거기 적으면 아무것도 그 값을 쓰지 못한다.
    @State private var startBarText: String
    @State private var endBarText: String
    /// v2.0 (감사 회귀 수정): 시트를 열 때의 초기 문자열. 두 칸은 앱이 **추정한** 기존 압력으로
    ///   미리 채워지므로, 이것과 비교하지 않으면 '위치만 고치고 저장'해도 추정치가
    ///   사용자 입력으로 승격되고 '추정' 태그가 사라진다(SAC도 추정치를 실측처럼 재계산).
    private let initialStartBarText: String
    private let initialEndBarText: String

    init(log: DiveLog, viewModel: iPhoneDiveViewModel) {
        self.log = log
        self.viewModel = viewModel
        _location = State(initialValue: log.location ?? "")
        _note = State(initialValue: log.note)
        _buddy = State(initialValue: log.buddy)
        let s0 = log.startBar > 1 ? String(Int(log.startBar.rounded())) : ""
        let e0 = log.endBar > 1 ? String(Int(log.endBar.rounded())) : ""
        _startBarText = State(initialValue: s0)
        _endBarText = State(initialValue: e0)
        initialStartBarText = s0
        initialEndBarText = e0
    }

    /// 프리다이브 로그에는 탱크가 없다 — 압력 칸을 띄우지 않는다.
    private var showsPressureFields: Bool { (log.diveMode ?? .scuba) != .freedive }
    private var parsedStart: Double? { SPGPressureInput.parse(startBarText) }
    private var parsedEnd: Double? { SPGPressureInput.parse(endBarText) }
    /// 둘 다 있고 시작 > 종료일 때만 저장한다. 한쪽만으로는 소모량을 알 수 없다.
    /// v2.0.1 (감사 3라운드, F085): 단위는 bar 고정인데 종전 판정(`s > 1 && e >= 0 && s > e`)은 psi로 적은
    ///   3000/700을 그대로 통과시켰다. 저장 경로(updateDiveLog)와 **같은 순수 함수**로 판정한다.
    private var pressureVerdict: SPGPressureInput.Verdict {
        SPGPressureInput.validate(startBar: parsedStart, endBar: parsedEnd)
    }
    private var pressureIsValid: Bool { pressureVerdict == .valid }
    /// 범위 밖(대개 psi 입력)은 '시작 > 종료' 안내가 거짓이 된다(3000 > 700은 참이다) — 문구를 가른다.
    private var pressureErrorText: String {
        guard pressureVerdict == .outOfRange else { return "log.pressure_invalid".localized }
        return String(format: "log.pressure_out_of_range".localized,
                      Int(SPGPressureInput.startBarRange.lowerBound),
                      Int(SPGPressureInput.startBarRange.upperBound))
    }
    /// 두 압력 칸에 대한 판정 — 저장 차단·빨간 안내·'실제로 고쳤는가'가 모두 여기서 나온다.
    /// 판정 자체는 순수 함수에 있고(뷰의 private 프로퍼티는 XCTest가 부를 수 없다) 시트는 인자만 넘긴다.
    /// EditLogPressureGateTests가 그 **인자 목록까지** 고정한다 — 초기 스냅샷 자리에 현재 값을 넣으면
    /// 판정이 영원히 '안 고침'이 되어 저장 차단이 통째로 사라진다.
    private var pressureDecision: SPGPressureInput.SheetDecision {
        SPGPressureInput.sheetDecision(startText: startBarText,
                                       endText: endBarText,
                                       initialStartText: initialStartBarText,
                                       initialEndText: initialEndBarText)
    }
    /// 다이버가 실제로 칸을 건드렸는가. 이미 사용자 입력으로 표시된 로그는 재저장해도 표시를 유지한다.
    private var pressureWasEdited: Bool { pressureDecision.wasEdited }
    /// v2.1.1 (2026-09-25): 저장 payload — '실측' 승격은 종료 칸을 고쳤을 때(또는 이미 실측일 때)만이다.
    ///   종료 칸 프리필은 워치의 추정 종료압이라, '둘 중 하나라도 고침'으로 승격하면 시작만 고친 저장이
    ///   추정 SAC를 개인 기준에 가르친다. 규칙은 순수 함수 한 곳(SPGPressureInput.savePayload)에 있다.
    private var pressurePayload: SPGPressureInput.SavePayload {
        SPGPressureInput.savePayload(start: parsedStart, end: parsedEnd, isValid: pressureIsValid,
                                     wasEdited: pressureWasEdited,
                                     endWasEdited: pressureDecision.endWasEdited,
                                     alreadyUserEntered: log.pressureUserEntered == true)
    }
    /// 저장 가능 여부 — **다이버가 고친** 압력이 유효하지 않을 때만 막는다.
    ///
    /// v1.1.7 (출시 감사): 종전에는 그대로 저장하고 시트를 닫으면서 압력만 조용히 버렸다.
    ///   빨간 안내(`log.pressure_invalid`)는 떠 있었지만 '저장'이 평소처럼 동작하고 화면이
    ///   닫히니, 다이버는 저장됐다고 믿는다 — 실패를 성공처럼 보여준 셈이다.
    /// v2.0.1 (핫픽스): 그 조건이 `입력 있음 && 유효하지 않음`이라 **손대지 않은 프리필**까지 막았다.
    ///   2.0 (148)부터 종료압 추정의 바닥이 0이라(ScubaLogGasEstimate) 프리필이 '200 / 빈칸' = `.missing`이 되고,
    ///   가스를 다 쓴 다이브와 복구 finalize 로그는 시트가 열리는 순간부터 저장이 잠겨 위치·메모조차 고칠 수 없었다.
    ///   빠져나오려면 SPG 값을 지어내야 했고, 그 숫자는 실측으로 저장된다.
    private var canSave: Bool {
        !(showsPressureFields && pressureDecision.blocksSave)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DiveSpacing.lg) {
                    fieldGroup(title: "log.location".localized,
                               placeholder: "log.no_location".localized,
                               text: $location, multiline: false)
                    fieldGroup(title: "log.buddy".localized,
                               placeholder: "",
                               text: $buddy, multiline: false)
                    fieldGroup(title: "log.notes".localized,
                               placeholder: "",
                               text: $note, multiline: true)

                    if showsPressureFields {
                        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                            HStack(spacing: DiveSpacing.md) {
                                pressureField(title: "log.start_pressure".localized, text: $startBarText)
                                pressureField(title: "log.end_pressure".localized, text: $endBarText)
                            }
                            // 빨강은 '지금 이 값이 틀렸다'일 때만. 손대지 않은 `.missing`(종료압 미기록)은
                            // 틀린 값이 아니라 없는 값이다 — 여기에 '둘 다 입력하라'를 빨갛게 띄우면
                            // 다이버가 SPG 숫자를 지어내고, 그것이 실측으로 저장된다.
                            // 반대로 .outOfRange/.notDecreasing은 손대지 않아도 빨갛다(147이 psi로 저장한 3000/700).
                            Text(pressureDecision.hintIsError
                                 ? pressureErrorText
                                 : "log.pressure_hint".localized)
                                .font(DiveTypography.Phone.caption)
                                .foregroundColor(pressureDecision.hintIsError
                                                 ? DiveColors.statRose : DiveColors.iphoneLabelSecondary)
                        }
                    }
                }
                .padding(DiveSpacing.lg)
            }
            .background(DiveColors.iphoneBg.ignoresSafeArea())
            .navigationTitle("log.edit_title".localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel".localized) { dismiss() }
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("button.save".localized) {
                        viewModel.updateDiveLog(
                            id: log.id, location: location, note: note, buddy: buddy,
                            // v2.0 (감사 회귀 수정): 실제로 고쳤을 때만 압력을 넘긴다.
                            //   넘기지 않으면 updateDiveLog가 pressureUserEntered를 건드리지 않아
                            //   '추정' 상태가 그대로 유지된다.
                            // v2.1.1 (2026-09-25): 시작만 고쳤으면 시작압만 넘긴다(endBar nil) — 실측 승격 없음.
                            startBar: pressurePayload.startBar,
                            endBar: pressurePayload.endBar)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundColor(canSave ? (log.diveMode ?? .scuba).primaryColor
                                             : DiveColors.iphoneLabelTertiary)
                    .disabled(!canSave)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// 압력 입력 칸 — 숫자 키패드, bar 접미사.
    @ViewBuilder
    private func pressureField(title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            Text(title)
                .font(DiveTypography.Phone.label)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            HStack(spacing: 4) {
                TextField("—", text: text)
                    .keyboardType(.numberPad)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                    // v2.0.1 (감사 3라운드, F085): 단위는 bar 고정 — 화면 접미사만 있고 VoiceOver는 "—"만
                    //   읽어 단위를 알 수 없었다. psi로 적는 실수를 줄이려면 단위를 먼저 들려줘야 한다.
                    .accessibilityLabel(Text("\(title) (bar)"))
                Text("bar")
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
            }
            .padding(DiveSpacing.md)
            .background(DiveColors.iphoneElevated)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous))
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func fieldGroup(title: String, placeholder: String, text: Binding<String>, multiline: Bool) -> some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            Text(title)
                .font(DiveTypography.Phone.label)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
            if multiline {
                TextField(placeholder, text: text, axis: .vertical)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                    .lineLimit(3...6)
                    .padding(DiveSpacing.md)
                    .background(DiveColors.iphoneElevated)
                    .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous))
            } else {
                TextField(placeholder, text: text)
                    .font(DiveTypography.Phone.body)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                    .padding(DiveSpacing.md)
                    .background(DiveColors.iphoneElevated)
                    .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous))
            }
        }
    }
}

// MARK: - 비행 금지 섹션 색 (순수 — 테스트 대상)

/// 로그 상세 비행 금지 섹션의 상태 표현.
///
/// Datum(UIRenewal.datumSurfaces, 오너 결정 2026-09-27 §1.3·§6): 빨강은 비행 금지 **중**에만, 초록은 쓰지 않는다. 최소
/// 대기가 끝난 상태는 위젯의 종료 상태처럼 중립(보조 라벨색 + 윤곽 비행기 글리프, 체크 없음)이다 — '최소 대기 종료'는
/// 지침 시간이 지났다는 사실이지 비행해도 된다는 판정이 아니다. 섹션 머리 글리프는 상태가 아니라 정체성이라 질소
/// 잉크(비행 금지·수면 휴식 = ink.nitrogen)다. 레거시는 머리 글리프가 해제 뒤에도 빨강이었고 종료는 초록 체크였다.
/// 비행 금지 **중**의 빨강(ndlDanger)은 두 경로 모두 그대로다.
enum NoFlySectionStyle {
    static func headerGlyphColor(datum: Bool) -> Color {
        datum ? Datum.Color.inkNitrogen : DiveColors.ndlDanger
    }
    static func endedColor(datum: Bool) -> Color {
        datum ? Datum.Color.textSecondary : DiveColors.safe
    }
    static func endedGlyph(datum: Bool) -> String {
        datum ? "airplane.circle" : "checkmark.circle.fill"
    }
}
