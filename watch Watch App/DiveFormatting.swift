//
//  DiveFormatting.swift
//  watch Watch App
//
//  다이브 화면 공용 시간 포맷 — 순수 함수 모음.
//
//  v1.1.7 (2026-09 구조 정리): DiveMainView.swift에 private 인스턴스 메서드로 있던
//    순수 포맷터를 분리했다. 상태를 읽지 않는 함수가 8,000줄 뷰 안에 있으면 재사용도
//    테스트도 불가능하다. 시그니처·구현·호출 결과는 그대로다.
//

import Foundation
import CoreGraphics

#if os(watchOS)

enum DiveFormatting {

    private static let shortTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
    static func timeString(from seconds: Int) -> String {
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    static func noFlyTimeString(_ seconds: Int) -> String {
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        return String(format: "%dh%02d", h, m)
    }

    static func shortTime(_ date: Date) -> String {
        Self.shortTimeFormatter.string(from: date)
    }
}

#endif

// MARK: - 다이브 요약 헤더의 폭 예산

/// 요약 화면 제목의 기하 — 시스템 시계(x 150..193, y 8..28) 왼쪽에 들어가야 한다. 뷰와 테스트가 같은 값을 쓴다.
enum DiveSummaryHeader {
    static let leadingInset: CGFloat = 20          // 아래 헤어라인의 좌우 여백과 같다
    static let clockLeftEdge: CGFloat = 148        // 히어로 라벨 행과 같은 한계(시계 x 150에서 2pt)
    static var titleWidth: CGFloat { clockLeftEdge - leadingInset }     // 128pt
    static let fontSize: CGFloat = 12
    static let tracking: CGFloat = 1.5
    static let minimumScale: CGFloat = 0.85        // 바닥 10.2pt — 8pt 하한 위
}

/// 입수 직후 2초 스플래시("DIVING" + 워터락 켜짐)의 제목 조판값. 테스트(DiveStartSplashFitTests)가 14개 언어를 잰다.
///
/// v2.1 (2026-09-22, 전체 점검): 28pt 블랙 + 자간 4에 줄 제한이 없어, 화면 폭보다 긴 한 단어가 단어 중간에서 끊겼다 —
///   pl `NURKOWANI / E`(라이브 다이브 캡처로 확인), ru `ПОГРУЖЕНИ / Е`. 한 줄 고정 + 폭 맞춤 축소로 바꾼다.
enum DiveStartSplash {
    static let titleSize: CGFloat = 28
    static let titleTracking: CGFloat = 4
    static let horizontalInset: CGFloat = 12
    /// 가장 긴 번역(de `TAUCHGANG LÄUFT`)도 8pt 하한 위에서 한 줄에 들어가는 비율. 28 × 0.4 = 11.2pt.
    static let titleMinimumScale: CGFloat = 0.4
    /// 49mm 울트라 캔버스 폭(205pt)에서 좌우 여백을 뺀 제목 폭.
    static var titleWidth: CGFloat { 205 - horizontalInset * 2 }
}

// MARK: - 다이브 화면 상단 배너·토스트의 줄 예산

/// 상단 오버레이 스택(차단 사유 토스트 · HealthKit 사전 안내)의 줄 수와 표시 시간.
/// `WatchOverlayTextFitTests`가 14개 언어의 실제 문구를 워치 폰트로 줄바꿈해 이 줄 수 안에 드는지 잰다.
///
/// v2.1 (2026-09-22, 전체 점검): 셋 다 `lineLimit(2)`였다. 차단 사유 토스트는 **영어에서도** 세 줄이 필요해
///   문장 끝의 행동 지시('Use your backup computer.', 'Start with the Action Button.')가 말줄임표로 사라졌고,
///   안전정지 미완료 배너는 pl·ru에서 잘렸다(폴란드어 라이브 다이브 캡처로 확인).
/// 2.2: 안전정지 미완료 배너의 줄 수·폭은 여기서 나갔다 — Datum OFF 클래식은 ClassicTopBannerLayout(fix/classic-truncation),
///   Datum 클래식은 DatumTopBannerLayout(추가 결정 5, 2026-09-28)이 정하고 각자의 테스트가 14개 언어를 잰다. 그 배너의 옛 띠
///   (11pt · 세 줄 · 폭 148pt)는 Datum 클래식에서만 남아 있다가 DatumTopBanner로 바뀌어 없어졌다.
enum WatchTopBannerText {
    /// de/es/fr/it/pl/pt-BR의 모션 권한 토스트('…Action Button starten.')가 다섯 줄이다 — 그보다 적으면 끝의 행동 지시가 잘린다.
    static let toastLines = 5
    /// 오버레이 스택 좌우 4 + 토스트 좌우 10 + 아이콘(12pt 심볼 ≈14) + 간격 6을 뺀 글자 폭(205pt 캔버스).
    static let toastTextWidth: CGFloat = 205 - 8 - 20 - 14 - 6

    /// 읽는 데 필요한 시간 — 초당 약 15자, 3초 이상 6초 이하.
    static func toastDuration(for message: String) -> TimeInterval {
        min(6.0, max(3.0, Double(message.count) / 15.0))
    }
}

// MARK: - 다이브 뷰의 idle 탈출구

/// v2.1 (2026-09-22, 전체 점검): 스쿠버 idle 화면(Ready도 다이브도 아닌 0 m 계기판)에서 **런처로 돌아가는 길**.
///
/// 결함: Ready 진입이 거절되면(HealthKit 꺼짐 · 건강 권한 거부 · 권한 대기 · 감압 위반 잠금) 사용자는 0 m 계기판에 갇혔다.
///   다이브 뷰는 루트에 NavigationStack 없이 마운트되고, 탈출 경로는 Ready 취소(`.ExitDiveView`)와 요약의 Done뿐이었다 —
///   둘 다 이 상태에서는 도달할 수 없다. 로그북의 START DIVE는 Ready 플래그 없이 들어와 같은 화면에 떨어졌다.
///   액션 버튼은 거절 토스트만 반복했다.
///
/// 판정은 여기 한 곳이다. **살아 있는 다이브를 절대 닫지 않는다** — 센서 상실 hold와 수중 재부팅 복구 대기는
///   isDiving == false인 살아 있는 다이브이고(ActionButtonScubaRoute와 같은 순서로 먼저 본다), 물 접촉 증거가 있으면
///   idle에서 자동 입수가 진행 중일 수 있어 역시 제외한다. 요약·종료 확인·감압 위반 같은 모달은 자기 버튼을 가진다.
enum IdleDiveViewExit {
    static func isAvailable(isScuba: Bool, isDiving: Bool, isReadyMode: Bool, isDiveEnding: Bool,
                            sessionActive: Bool, sensorLostHoldActive: Bool, pendingUnderwaterRecovery: Bool,
                            modalShowing: Bool, inWater: Bool) -> Bool {
        guard isScuba else { return false }
        if sensorLostHoldActive || pendingUnderwaterRecovery { return false }
        if isDiving || isDiveEnding || sessionActive || isReadyMode { return false }
        if modalShowing || inWater { return false }
        return true
    }

    /// 물 접촉 증거의 수심 기준 — Ready 타임아웃 보류(tick1s)와 같은 값(CM 수몰 보고 또는 0.3 m 이상).
    static let inWaterDepthMeters: Double = 0.3

    // 기하(캔버스 205×251 좌표). 시스템 시계(x 150..193, y 8..28)의 **왼쪽 거울 자리** — watchOS 내비게이션 막대의
    //   뒤로 가기 버튼이 있는 곳이다. V5 히어로와 SURFACE 화면은 이 칸이 비어 있다(레일은 y 31.5부터, 판독부는 x 40부터).
    static let glyphCenter = CGPoint(x: 18, y: 18)
    /// 클래식(미니멀) 계기판은 헤더(y 16..32)가 x 8에서 물결 아이콘(15×12pt)으로 시작하고 제목은 x 25부터다.
    ///   그 아이콘 자리에 갈매기표를 **대신** 그린다('‹ DIVE MODE' — 내비게이션 막대 관용). 검은 가림판은 아이콘 칸만 덮는다.
    static let legacyGlyphCenter = CGPoint(x: 15.5, y: 24)
    static let legacyIconMask = CGSize(width: 17, height: 15)
    static let hitSize: CGFloat = 30

    /// 갈매기표를 그릴 모서리가 비어 있는가 — V5는 히어로(0페이지)만. 페이지 2·4는 라벨이 x 12, y 18..23에서 시작한다.
    static func cornerIsFree(legacyLayout: Bool, pageIndex: Int) -> Bool {
        legacyLayout || pageIndex == 0
    }
}

// MARK: - Ready 오버레이의 세로 예산

/// v2.1 (2026-09-22, 전체 점검): Ready 오버레이는 안전 영역을 존중하는 평범한 `.overlay`라 높이가 기기마다 달랐고,
///   고정 행의 합이 그 높이를 넘었다 — ru는 대기 중에도, 모든 언어는 AUTO-START가 붙으면 넘쳤다. SwiftUI는 넘치는 만큼
///   여러 줄 안내를 먼저 줄이는데, 줄어드는 쪽이 워터락 중 **유일한 탈출 안내**(`ready.crown_unlock_hint`)였다.
///   이제 오버레이는 캔버스(251pt)에 직접 놓이고 위는 시계 행(y ≤ 28)을 비운다. 행 구성:
///   · 워터락이 걸려 있으면 크라운 안내, 풀려 있으면(디버그·시뮬레이터) 취소 버튼 — 둘 중 하나. 잠금 중 버튼은 누를 수 없다.
///   · AUTO-START 진행 중(수심 ≥ 1.2 m, ≤ 10 s)에는 두 안내 **대신** 진행률을 그린다(더하지 않는다).
///   `Audit21W1watchdivemainTests`가 14개 언어의 실제 문구를 워치 폰트로 줄바꿈해 이 예산 안인지 잰다.
enum ReadyOverlayLayout {
    static let canvasHeight: CGFloat = 251
    static let topInset: CGFloat = 28          // 시스템 시계 행(y 8..28) 아래에서 시작
    static let bottomInset: CGFloat = 6
    static let horizontalPadding: CGFloat = 10 // 둥근 화면 가장자리에 글자가 붙지 않게
    /// 행 간격 — 종전 6에서 5. ru 크라운 안내가 워치 폰트에서 네 줄이 되어도 예산 안에 들도록(테스트는 6% 넓혀서도 잰다).
    static let spacing: CGFloat = 5
    static var availableHeight: CGFloat { canvasHeight - topInset - bottomInset }   // 217
    static var contentWidth: CGFloat { 205 - horizontalPadding * 2 }                // 185
    /// 액션 버튼 안내: 점(6) + 간격(6)
    static var actionHintTextWidth: CGFloat { contentWidth - 12 }
    /// 크라운 안내: 아이콘(10pt 심볼 ≈16) + 간격(6)
    static var crownHintTextWidth: CGFloat { contentWidth - 22 }
    /// AUTO-START 줄은 한 줄 고정. 11pt × 0.8 = 8.8pt — 8pt 하한 위.
    static let autoStartMinimumScale: CGFloat = 0.8

    /// 오버레이의 세로 합 — 뷰의 구조와 같은 식이다:
    ///   `VStack(spacing: 0) { Spacer(0); VStack(spacing: s) { 행… }; Spacer(minLength: 잠금 ? 0 : s); [취소] }`.
    static func contentHeight(rowHeights: [CGFloat], cancelButtonHeight: CGFloat?) -> CGFloat {
        let rows = rowHeights.reduce(0, +) + spacing * CGFloat(max(0, rowHeights.count - 1))
        guard let cancel = cancelButtonHeight else { return rows }
        return rows + spacing + cancel
    }
}

/// v2.1 (2026-09-22, 전체 점검): Ready 자동 해제까지 남은 시간.
///   tick1s는 물 접촉(CM 수몰 또는 0.3 m 이상) 동안 300 s 타임아웃을 **보류**하고 6배 상한(30분)에서만 해제한다.
///   화면은 `timeout − elapsed`를 0에서 멈춰 노란 'AUTO-CANCEL 0:00'을 최대 25분 보여 줬다 — Ready가 이미 풀린 것처럼
///   읽히는데 자동 시작은 그대로 무장돼 있었다. 보류 구간에서는 실제로 해제가 일어날 상한까지 남은 시간을 센다
///   (물에서 나오면 tick이 즉시 해제하므로 이 값이 거짓이 되는 구간은 없다).
enum ReadyAutoCancelCountdown {
    /// tick1s의 절대 상한 배수 — 이 상수가 단일 출처다.
    static let hardCapMultiplier = 6

    static func remainingSeconds(elapsed: Int, timeout: Int) -> Int {
        if elapsed < timeout { return timeout - elapsed }
        return max(0, timeout * hardCapMultiplier - elapsed)
    }
}

// MARK: - 클래식 알람 배너의 점멸

/// v2.1 (2026-09-22, 전체 점검): 클래식(미니멀) CRITICAL 배너가 **배너 전체**를 1.0 ↔ 0.35로 점멸했다 — 검은 글자 on
///   빨강의 대비가 골마다 ≈1.4:1로 떨어졌고, 워터락 중에는 탭(acknowledge)이 막혀 점멸이 알람 내내 이어졌다.
///   CLAUDE.md: 알람 점멸은 값을 읽을 수 없는 밝기로 내리지 않는다. 이제 글자·아이콘은 늘 불투명하고 **배경만**
///   V5와 같은 진폭(0.86–1.0)으로 맥동한다. 골에서의 대비는 테스트가 계산한다(≥ 3:1).
enum ClassicAlarmBannerFlash {
    /// CRITICAL 배경 알파(`Color.red.opacity(0.85)`).
    static let criticalBackgroundAlpha: Double = 0.85
    /// 골의 배경 배율 — V5 수심 숫자 맥동(0.86 + sin·0.14)의 바닥과 같다.
    static let troughFactor: Double = 0.86

    /// 0.5 s 주기 온/오프. 점멸이 아니면 1.0.
    static func backgroundFactor(isFlashing: Bool, time: TimeInterval) -> Double {
        guard isFlashing else { return 1.0 }
        return Int(time * 2) % 2 == 0 ? 1.0 : troughFactor
    }
}

// MARK: - 안전정지 미완료 — V5 신호

/// v2.1 (2026-09-22, 전체 점검): 안전정지 미완료 배너는 채워진 주황 타일이고, 상단 배너 중 유일하게 레이아웃 게이트가
///   없어 V5 히어로(DEPTH 라벨 행과 62pt 수심 숫자 윗부분)를 5초간 덮었다. 배터리 배너 선례대로 타일은 클래식에만 두고,
///   V5에는 알람 원인 칩(aux)으로 같은 순간을 알린다 — 햅틱(CAUTION 2회)은 AlarmEngine이 이미 낸다.
///   코드는 ASCENT · SENSOR DELAY · CEILING ↓ 와 같은 **비로컬라이즈 다이브 코드**다(새 문자열 키 없음).
///   11자라 V5AlarmCauseChip의 `code.count <= 12`를 지켜 아이콘이 붙고, 폭은 테스트가 칩 텍스트 예산 안인지 잰다.
enum SafetyStopIncompleteCue {
    static let v5ChipCode = "STOP MISSED"
    /// 칩 텍스트 예산 — AlarmCauseChipPolicy 주석: 히어로 칩 102 − 여백 10 − 아이콘 12 − 간격 3.
    static let chipTextBudget: CGFloat = 77

    /// 배너 플래그의 **상승 엣지**에서 한 번만, V5에서만.
    static func firesV5Chip(bannerNow: Bool, bannerBefore: Bool, useLegacyLayout: Bool) -> Bool {
        bannerNow && !bannerBefore && !useLegacyLayout
    }
}

// MARK: - 다이브 요약의 평균 수심

/// v2.1 (2026-09-22, 전체 점검): 복구 finalize(수중 재부팅 · 센서 상실 hold)가 누적값 스냅샷을 찾지 못하면 avgDepth는
///   0 = 모름으로 남는다. 요약은 그 0을 'AVG 0.0 m'라는 측정값처럼 그렸다 — 옆의 MAX는 실측이라 불가능한 조합이다.
///   바로 옆 TEMP 칸은 모를 때 그리지 않고, 아이폰은 같은 '모름'을 '—'로 쓴다.
enum DiveSummaryAvgDepth {
    static func isKnown(_ meters: Double) -> Bool { meters > 0 }
    static let unknownText = "—"
}
