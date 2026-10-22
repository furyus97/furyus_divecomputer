import SwiftUI

// v1.2: 로그 표시 단위 변환 헬퍼 (사용자 설정 반영). 파일 스코프 private.
private func logDepthVal(_ m: Double) -> String {
    let st = WatchSettingsManager.shared.settings
    // v1.1.7 (2026-09 감사): String(format:)은 C 로케일이라 소수 구분자가 항상 마침표였다.
    //   쉼표를 쓰는 9개 로케일(de/fr/es/it/nl/pl/pt-BR/ru/tr)에서 다이브 중 히어로는 "18,5",
    //   같은 다이브의 로그북 항목은 "18.5"로 갈렸다. UnitConversion.decimal은 NumberFormatter라 로케일을 따른다.
    return st.depthUnit == .feet
        ? UnitConversion.decimal(UnitConversion.depthInFeet(fromMeters: m), fractionDigits: 0)
        : UnitConversion.decimal(m, fractionDigits: 1)
}
private func logDepthSym() -> String { WatchSettingsManager.shared.settings.depthUnit.symbol }
/// 로그북의 수온 표기. **없는 값은 없다고 적는다.**
///
/// v2.0 (2026-09, 사용성 감사): -99는 '수온 샘플이 없었다'는 센티넬인데(makeDiveLog가 nil로 바꾼다)
///   이 화면은 그대로 포맷해 `-99°C`를 찍었다. 수심 센서를 안 쓰는 STA/DYN 세션은 센서 수온이
///   신선할 때만 값이 있으므로 이 상태가 흔하고, 크래시 복구 로그도 마찬가지다.
///   다이버가 자기 로그에서 영하 99도를 보는 것은 데이터가 틀렸다는 신호로 읽힌다.
private func logFmtTemp(_ c: Double) -> String? {
    guard c > -50 else { return nil }
    let st = WatchSettingsManager.shared.settings
    return st.temperatureUnit == .fahrenheit
        ? String(format: "%.0f\u{00B0}F", UnitConversion.celsiusToFahrenheit(c))
        : String(format: "%.0f\u{00B0}C", c)
}

import SwiftData

#if os(watchOS)

// MARK: - Watch Logbook View (SwiftData)

struct WatchLogbookView: View {
    @Query(sort: \DiveLogRecord.date, order: .reverse) private var diveLogs: [DiveLogRecord]
    @ObservedObject private var diveLogStore = DiveLogStore.shared  // v4.0.1: 저장 실패 경고용

    // v1.1.2 (2026-06): 잘못 기록된 다이브를 워치에서 삭제 — 확인 다이얼로그 대상 레코드.
    //   @State에 record를 들고 confirmationDialog로 한 번 더 확인 후 DiveLogStore.deleteDiveLog(id:) 호출.
    //   리스트는 @Query라 SwiftData context.save() 직후 자동 갱신(수동 refresh 불필요).
    @State private var pendingDeleteDive: DiveLogRecord? = nil

    var onStartDive: (() -> Void)? = nil

    // v1.2 (2026-06 실사용 잔여): SwiftData 스토어 격리 1회 고지 — onAppear에서 플래그를 읽고 즉시 해제,
    //   이번 화면 인스턴스의 표시 여부는 @State로 유지(격리 직후 새 스토어는 비어 있으므로 빈 상태에서도 표시).
    @State private var showQuarantineNotice = false

    /// 2.3 Datum (§1.1): 플래그가 켜지면 보드 블루 #4BA3EC, 꺼지면 종전 브랜드 시안.
    private var brandCyan: Color { DatumWatchPalette.accent(legacy: Color(red: 0.20, green: 0.77, blue: 0.82)) }
    private let cardBg = DiveColors.surfaceCard
    private let labelColor = DiveColors.labelSecondary
    private let dimColor = Color(white: 0.60)
    private let warningColor = Color(red: 0.95, green: 0.65, blue: 0.20)

    /// v2.1 (2026-09-22, 전체 점검): 단건 삭제의 save가 실패했을 때의 안내. 종전에는 다이얼로그만 닫히고
    ///   행은 그대로, 오류는 아무도 읽지 않는 프로퍼티(그것도 한국어 리터럴)에만 적혀 '삭제가 무시됐다'로 보였다.
    @State private var showDeleteFailed = false

    var body: some View {
        Group {
            if diveLogs.isEmpty && diveLogStore.unsavedDivesCount == 0 && !showQuarantineNotice {
                emptyStateView
            } else {
                VStack(spacing: 0) {
                    // v1.2: SwiftData 격리 1회 고지 행 (있을 때만) — 격리 직후엔 로그가 비어 있어 빈 상태 위에도 떠야 함
                    if showQuarantineNotice {
                        quarantineNoticeRow
                    }
                    // v4.0.1: 저장 실패 배너 (있을 때만)
                    if diveLogStore.unsavedDivesCount > 0 {
                        unsavedDivesBanner
                    }
                    if !diveLogs.isEmpty {
                        diveListView
                    } else if LogbookEmptyState.showsEmptyCopy(unsavedCount: diveLogStore.unsavedDivesCount) {
                        emptyStateView
                    } else {
                        // v2.1 (2026-09-22, 전체 점검): 저장되지 못한 다이브가 있을 때 '다이빙 기록 없음 — 첫 다이빙을
                        //   시작하세요'를 그 배너 바로 아래에 그려, 한 화면이 '기록이 없다'와 '저장 안 된 다이빙 1개'를
                        //   동시에 말했다. 이 상태의 내용은 배너(개수 + 탭하여 재시도)다.
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .background(Color.black)
        .alert("logbook.delete.failed_title".localized, isPresented: $showDeleteFailed) {
            Button("button.ok".localized, role: .cancel) { }
        } message: {
            Text("logbook.delete.failed_body".localized)
        }
        .onAppear {
            // v1.2 (2026-06 실사용 잔여): 격리 플래그 감지 → 1회 표시 후 즉시 해제 (dateKey는 진단용으로 보존)
            if UserDefaults.standard.bool(forKey: SwiftDataQuarantineNotice.flagKey) {
                showQuarantineNotice = true
                UserDefaults.standard.removeObject(forKey: SwiftDataQuarantineNotice.flagKey)
            }
        }
    }

    // v4.0.1: 저장 실패 배너 — 클릭 가능한 영역으로 사용자에게 명시적 알림
    // v4.0.7: 탭 시 수동 재시도 트리거 (이전: 단순 표시만)
    private var unsavedDivesBanner: some View {
        Button {
            // v1.2 (2026-06 정밀): 수동 재시도 후 햅틱 피드백 — 설정 정리(cleanup) 패턴과 일치.
            //   retryUnsavedSaves()는 @MainActor에서 context.save()를 동기 수행하고 성공 시
            //   updateUnsavedFlags()로 unsavedDivesCount를 갱신하므로, 반환 직후 0으로 떨어졌으면
            //   전부 저장 성공(.success), 아니면 아직 미저장 남음(.failure).
            diveLogStore.retryUnsavedSaves()
            WKInterfaceDevice.current().play(diveLogStore.unsavedDivesCount == 0 ? .success : .failure)
        } label: {
            // v2.1 (2026-09-22, 전체 점검): '탭하여 지금 재시도'가 lineLimit(1)로 de/fr/nl/ru/tr에서 '…'로 잘렸다 —
            //   데이터 손실 상태에서 이 배너가 버튼이라는 유일한 안내다. 줄 제한 없이 감싸고(측정상 최대 두 줄),
            //   텍스트 열과 화살표 사이의 Spacer(간격 6을 양쪽에 한 번씩 더 먹는다)를 없애 열이 남는 폭을 전부 갖게 한다.
            //   폭은 LogbookEmptyState.bannerTextColumnWidth — 테스트가 14개 로케일을 잰다.
            HStack(spacing: LogbookEmptyState.bannerSpacing) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(warningColor)
                    .frame(width: LogbookEmptyState.bannerIconWidth)
                VStack(alignment: .leading, spacing: 1) {
                    Text(String(format: "logbook.unsaved.title".localized, diveLogStore.unsavedDivesCount))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("logbook.unsaved.retry_now".localized)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(warningColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(warningColor)
                    .frame(width: LogbookEmptyState.bannerIconWidth)
            }
            .padding(.horizontal, LogbookEmptyState.bannerInnerPadding)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(warningColor.opacity(0.15))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(warningColor.opacity(0.4), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, LogbookEmptyState.bannerOuterPadding)
        .padding(.top, 6)
    }

    // v1.2 (2026-06 실사용 잔여): SwiftData 스토어 격리 1회 고지 행 — 정보성(탭 동작 없음, 경고색 아닌 브랜드색).
    //   과거 로그 파일은 default.corrupt.store로 보존되어 있고, 동기화된 로그는 iPhone 로그북에 남아 있을 수 있다.
    private var quarantineNoticeRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "archivebox.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(brandCyan)
            Text("logbook.quarantine.notice".localized)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(Color(white: 0.7))
                .multilineTextAlignment(.leading)
                .lineLimit(3)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(brandCyan.opacity(0.10))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(brandCyan.opacity(0.35), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 6)
        .padding(.top, 6)
    }

    // MARK: - Empty State (Full redesign)

    /// v2.1 (2026-09-22, 전체 점검): 고정 높이 VStack(`.frame(width:height: geo.size)`, 스크롤 없음)의 이상 높이가
    ///   ~244pt로, 내비게이션 바 아래 남는 ~210pt를 넘어 본문이 잘리거나 START DIVE 버튼이 화면 밖으로 밀렸다
    ///   (pt-BR 제목·pl 버튼은 두 줄이라 더 길다). 스크롤 안에 두고 화면보다 짧으면 가운데 정렬(minHeight)한다 —
    ///   어떤 로케일에서도 잘리지 않는다. 아이콘과 고정 여백도 줄였다.
    private var emptyStateView: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 8) {
                    // Wave icon
                    ZStack {
                        Circle()
                            .fill(brandCyan.opacity(0.08))
                            .frame(width: 44, height: 44)
                        Image(systemName: "water.waves")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundColor(brandCyan.opacity(0.5))
                    }

                    Text("logbook.empty.title".localized)
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundColor(DiveColors.labelPrimary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("logbook.empty.body".localized)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundColor(dimColor)
                        .multilineTextAlignment(.center)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)

                    // START DIVE button
                    if let onStartDive {
                        Button(action: onStartDive) {
                            HStack(spacing: 5) {
                                Image(systemName: "figure.water.fitness")
                                    .font(.system(size: 11, weight: .bold))
                                Text("logbook.start_dive_button".localized)
                                    .font(.system(size: 11, weight: .black, design: .rounded))
                                    .tracking(0.5)
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .foregroundColor(.black)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(brandCyan)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 10)
                        .padding(.top, 4)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .frame(minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    // MARK: - Dive List

    private var diveListView: some View {
        ScrollView {
            LazyVStack(spacing: 5) {
                // Header
                HStack(spacing: 4) {
                    Image(systemName: "book.fill")
                        .font(.system(size: 9))
                        .foregroundColor(brandCyan)
                    Text("logbook.title".localized)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundColor(labelColor)
                        .tracking(1)
                    Spacer()
                    Text(diveLogs.count == 1
                         ? "logbook.dive_count_one".localized
                         : String(format: "logbook.dive_count_other".localized, diveLogs.count))
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundColor(dimColor)
                        .monospacedDigit()
                }
                .padding(.horizontal, 4)
                .padding(.top, 4)

                ForEach(diveLogs) { dive in
                    NavigationLink(destination: DiveLogDetailView(dive: dive)) {
                        DiveLogRowCard(dive: dive)
                    }
                    .buttonStyle(.plain)
                    // v1.1.2 (2026-06): 행 길게 누르기 → 삭제 확인. ScrollView/LazyVStack 컨텍스트라
                    //   .swipeActions는 List 밖에서 무동작이고, .contextMenu(menuItems:)는 watchOS 7에서
                    //   deprecated → onLongPressGesture로 pendingDeleteDive를 세팅해 아래 확인 다이얼로그를 띄운다.
                    //   (탭은 NavigationLink가 상세로 이동, 길게누르기는 삭제 — 비-deprecated, 워치 정상 동작.)
                    .onLongPressGesture {
                        pendingDeleteDive = dive
                    }
                }
            }
            .padding(.horizontal, 6)
        }
        // v1.1.2 (2026-06): 삭제 확인 — 확정 시에만 DiveLogStore가 로컬 삭제 + iPhone 툼스톤 동기화.
        .confirmationDialog(
            "logbook.delete.confirm_title".localized,
            isPresented: Binding(get: { pendingDeleteDive != nil },
                                 set: { if !$0 { pendingDeleteDive = nil } }),
            titleVisibility: .visible
        ) {
            Button("button.delete".localized, role: .destructive) {
                // v2.1 (2026-09-22, 전체 점검): 실패를 조용히 삼키지 않는다 — 저장 공간이 가득 찬 순간(로그를
                //   지우려는 바로 그때)에 save가 실패하면 행이 그대로 남는데 아무 신호도 없었다.
                //   .failure 햅틱 + 안내. 다이얼로그가 내려가는 중에 alert를 올리면 표시가 누락될 수 있어 한 박자 늦춘다.
                if let dive = pendingDeleteDive, !DiveLogStore.shared.deleteDiveLog(id: dive.id) {
                    WKInterfaceDevice.current().play(.failure)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showDeleteFailed = true }
                }
                pendingDeleteDive = nil
            }
            Button("button.cancel".localized, role: .cancel) { pendingDeleteDive = nil }
        }
    }
}

// MARK: - Empty state / unsaved banner contract

/// v2.1 (2026-09-22, 전체 점검): 로그북 빈 상태와 저장 실패 배너의 규칙·폭. 뷰와 테스트가 같은 숫자를 읽는다.
///
/// 화면 폭 201pt = 205pt 캔버스 − 시스템 여백 2pt×2(런처와 같은 보수 가정).
enum LogbookEmptyState {
    /// '다이빙 기록 없음 — 첫 다이빙을 시작하세요'는 저장되지 못한 다이브가 **없을 때만** 맞는 말이다.
    static func showsEmptyCopy(unsavedCount: Int) -> Bool {
        unsavedCount == 0
    }

    static let screenWidth: CGFloat = 201
    static let bannerOuterPadding: CGFloat = 6
    static let bannerInnerPadding: CGFloat = 8
    static let bannerIconWidth: CGFloat = 12
    static let bannerSpacing: CGFloat = 6
    /// 배너 높이 예산 — 제목·재시도 안내가 각각 이 줄 수 안에 들어가야 한다(뷰는 줄 제한을 걸지 않는다: 잘림 금지).
    static let bannerLines = 2
    /// 배너 제목·재시도 안내가 쓰는 열(= 137pt) — Spacer 없이 아이콘 둘과 간격만 뺀다.
    static var bannerTextColumnWidth: CGFloat {
        screenWidth - 2 * bannerOuterPadding - 2 * bannerInnerPadding - 2 * bannerIconWidth - 2 * bannerSpacing
    }
}

// MARK: - Dive Log Row Card

struct DiveLogRowCard: View {
    let dive: DiveLogRecord

    /// 2.3 Datum (§1.1): 플래그가 켜지면 보드 블루 #4BA3EC, 꺼지면 종전 브랜드 시안.
    private var brandCyan: Color { DatumWatchPalette.accent(legacy: Color(red: 0.20, green: 0.77, blue: 0.82)) }
    private let cardBg = DiveColors.surfaceCard
    private let labelColor = DiveColors.labelSecondary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Top: date + dive number
            HStack {
                Text(dive.relativeDateString)
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundColor(Color(white: 0.6))
                Spacer()
                Text("#\(dive.diveNumber)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundColor(brandCyan)
                    .monospacedDigit()
            }

            // Main stats
            HStack(spacing: 12) {
                // 대표값 — 수심을 쓰는 종목은 최대수심, STA/DYN/DNF는 세션 대표값(거리/호흡정지).
                // v2.0.1 (감사 3라운드): 종전에는 무조건 maxDepth를 찍어 STA/DYN 세션이 '0.0m'로 보였다.
                //   판정은 DiveLogRecord.freediveUsesDepth 하나에서 온다(상세 화면과 같은 소스).
                HStack(spacing: 3) {
                    Image(systemName: dive.freediveUsesDepth
                          ? "arrow.down"
                          : (dive.freediveDiscipline == "STA" ? "timer" : "arrow.left.arrow.right"))
                        .font(.system(size: 9))
                        .foregroundColor(brandCyan)
                    Text(dive.freediveUsesDepth
                         ? logDepthVal(dive.maxDepth) + logDepthSym()
                         : (dive.freediveHeadlineText ?? "—"))
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .monospacedDigit()
                        .lineLimit(1)
                }

                // Duration
                HStack(spacing: 3) {
                    Image(systemName: "clock")
                        .font(.system(size: 9))
                        .foregroundColor(labelColor)
                    Text(dive.durationMinutes)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .monospacedDigit()
                }

                Spacer()

                // Temperature — 값이 없으면 칸 자체를 비운다(자리는 Spacer가 이미 잡는다).
                if let t = logFmtTemp(dive.temperature) {
                    Text(t)
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundColor(DiveColors.temperature)
                        .monospacedDigit()
                }
            }

            // Location
            if let location = dive.locationName {
                HStack(spacing: 3) {
                    Image(systemName: "mappin")
                        .font(.system(size: 9))
                        .foregroundColor(brandCyan)
                    Text(location)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundColor(brandCyan)
                        .lineLimit(1)
                }
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(cardBg)
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(Color(white: 0.15), lineWidth: 1)
                )
        )
    }
}

// MARK: - Legacy DiveLogEntry (kept for backward compatibility)

struct DiveLogEntry: Identifiable, Codable {
    let id: UUID
    let number: Int
    let date: Date
    let duration: TimeInterval
    let maxDepth: Double
    let avgDepth: Double
    let temperature: Double
    let location: String?
    let sac: Double?
    let notes: String?
    let diveMode: DiveMode?

    init(
        id: UUID = UUID(),
        number: Int,
        date: Date = Date(),
        duration: TimeInterval,
        maxDepth: Double,
        avgDepth: Double,
        temperature: Double,
        location: String? = nil,
        sac: Double? = nil,
        notes: String? = nil,
        diveMode: DiveMode? = nil
    ) {
        self.id = id
        self.number = number
        self.date = date
        self.duration = duration
        self.maxDepth = maxDepth
        self.avgDepth = avgDepth
        self.temperature = temperature
        self.location = location
        self.sac = sac
        self.notes = notes
        self.diveMode = diveMode
    }

    private enum CodingKeys: String, CodingKey {
        case id, number, date, duration, maxDepth, avgDepth, temperature, location, sac, notes, diveMode
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.number = try container.decode(Int.self, forKey: .number)
        self.date = try container.decode(Date.self, forKey: .date)
        self.duration = try container.decode(TimeInterval.self, forKey: .duration)
        self.maxDepth = try container.decode(Double.self, forKey: .maxDepth)
        self.avgDepth = try container.decode(Double.self, forKey: .avgDepth)
        self.temperature = try container.decode(Double.self, forKey: .temperature)
        self.location = try container.decodeIfPresent(String.self, forKey: .location)
        self.sac = try container.decodeIfPresent(Double.self, forKey: .sac)
        self.notes = try container.decodeIfPresent(String.self, forKey: .notes)
        self.diveMode = try container.decodeIfPresent(DiveMode.self, forKey: .diveMode)
    }
}

// MARK: - Stat Row

struct StatRow: View {
    let icon: String
    let label: String
    let value: String
    let color: Color

    var body: some View {
        HStack {
            Image(systemName: icon)
                .foregroundColor(color)
                .font(.subheadline)
                .frame(width: 24)
            Text(label)
                .font(.subheadline)
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
                .font(.headline)
                .foregroundColor(color)
        }
    }
}

#Preview {
    NavigationStack {
        WatchLogbookView()
    }
}

#endif
