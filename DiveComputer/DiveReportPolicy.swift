//
//  DiveReportPolicy.swift
//  DiveComputer (iPhone)
//
//  P1 재검증 (2026-07-20): synthetic 리포트 표시·집계 정책의 단일 소스.
//  합성(실측 프로파일 없음 — depthProfile == nil) 리포트는:
//   • 점수·심박·risk·stress·SAC·비교·권장·생성 summary를 어떤 화면에도 표시하지 않는다
//     (홈 히어로/목록 카드/상세/AI 대시보드 공통 — 이 파일 판정만 사용).
//   • PersonalBaseline·트렌드·평균·위험 집계 입력에서 완전히 제외한다.
//  허용: 원본 로그의 사실 값(수심·시간)과 summary-only 안내.
//  플래그 없이 전면 적용 — 합성 데이터를 실측처럼 표시/집계하는 것은 정확성 결함이다.
//  v2.1 (2026-09-22, 전체 점검): 실측 리포트의 0점은 표시한다(빈 리포트만 숨김). 목록 표시 순서도 여기서 정한다.
//

import Foundation

enum DiveReportPolicy {
    /// 합성 리포트 판정 — 실측 프로파일 부재가 유일한 마커(§F-2).
    nonisolated static func isSynthetic(_ report: DiveReport) -> Bool {
        report.depthProfile == nil
    }

    /// 점수/트렌드/평균/위험 집계 입력 — 합성 제외.
    nonisolated static func scoringReports(_ reports: [DiveReport]) -> [DiveReport] {
        reports.filter { !isSynthetic($0) }
    }

    /// 표시 가능한 점수 — 합성이면 nil(점수 자체를 숨김).
    /// v2.1 (2026-09-22, 전체 점검): 실측 리포트의 **0점은 점수다**. 전에는 `diveScore > 0`도 요구해, 감점이 100점을
    ///   넘긴 다이브(예: 감압 20분 이상 — 1분당 −5점)가 0으로 클램프되면 투데이 'AI 분석'이 그 리포트를 건너뛰고
    ///   그 전 다이브의 '92 — 매우 안정적인 다이브'를 최신처럼 보여줬다. 가장 검토가 필요한 다이브가 홈에서 사라진 것이다.
    ///   숨길 0은 분석할 샘플이 없을 때 엔진이 돌려주는 빈 리포트(emptyReport)뿐이다 — 그것은 이미 depthProfile이 nil이라
    ///   합성으로 걸러지지만, 프로파일이 붙은 채 저장된 경우까지 막도록 빈 리포트 표식(isEmptySentinel)을 따로 본다.
    nonisolated static func displayableScore(_ report: DiveReport?) -> Int? {
        guard let report, !isSynthetic(report), !isEmptySentinel(report) else { return nil }
        return report.diveScore
    }

    /// 분석할 샘플이 없을 때 DiveAnalysisEngine.emptyReport가 돌려주는 빈 리포트 — 0점·최대수심 0·시간 0.
    ///   실측 0점 리포트는 수심과 시간이 있으므로 여기에 걸리지 않는다.
    nonisolated static func isEmptySentinel(_ report: DiveReport) -> Bool {
        report.diveScore == 0 && report.maxDepth <= 0 && report.duration <= 0
    }

    /// 리포트 표시 순서 — 다이브 날짜 내림차순(최신 다이브가 위), 같은 날짜는 원래 순서 유지(안정 정렬).
    /// v2.1 (2026-09-22, 전체 점검): 목록이 `diveReports` 배열 순서를 그대로 그렸다. 배열은 삽입 순서가 섞여 있을 수 있다
    ///   (옛 로그에서 'AI 리포트 생성' 또는 늦게 도착한 샘플 파일 → insert(at: 0), 2.1 이전 저장본은 다음 삽입 전까지 그대로)
    ///   — 8월 다이브가 9월 다이브들 위에 섰다. 뷰가 그릴 때 정렬한다(최대 50개 — 비용 무시 가능).
    nonisolated static func byDiveDateDescending(_ reports: [DiveReport]) -> [DiveReport] {
        reports.enumerated()
            .sorted { a, b in
                a.element.diveDate != b.element.diveDate ? a.element.diveDate > b.element.diveDate : a.offset < b.offset
            }
            .map(\.element)
    }

    /// 표시 가능한 평균 심박(bpm) — 합성 리포트의 심박은 측정값이 아니므로 숨긴다(원칙 4: 합성은 HR·스트레스·상승위험
    /// 미표시). 0 이하는 '측정 안 됨'이다 — "0 bpm"이나 "--"를 값처럼 찍지 않도록 nil을 돌려준다.
    nonisolated static func displayableAverageHR(_ report: DiveReport?) -> Int? {
        guard let report, !isSynthetic(report), report.avgHR > 0 else { return nil }
        return Int(report.avgHR.rounded())
    }
}
