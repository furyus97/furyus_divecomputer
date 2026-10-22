//
//  DiveLogGasDisplay.swift
//  DiveComputer
//
//  v2.0.1 (감사 3라운드, F079 후속) — 로그 상세의 종료압·소모량·평균 SAC 표시 규칙(순수 함수).
//
//  트랜스미터가 없는 워치는 종료압·SAC를 **추정**으로만 쓰고, 추정할 근거가 없으면(크래시 직후 복구, 요약 스텁)
//  0을 저장한다. 폰은 이미 그 0을 '값 없음'으로 읽는다 — 공유 카드(`endBar > 1`), 재전송 병합(`endBar > 1`,
//  `avgSAC > 0`), 편집 시트 프리필(`endBar > 1`). 상세 화면만 그대로 찍어 "종료 0 bar · 사용 200 bar · 0.0 L/min"이
//  측정값처럼 보였다(모름이 '탱크를 다 썼다'로 읽힌다). 같은 센티넬로 '—'를 표시한다.
//
//  단, 다이버가 SPG를 직접 입력한 로그(`pressureUserEntered == true`)의 0 bar는 판독값이다 — 그대로 보인다
//  (SPGPressureInput은 종료 0 bar를 허용한다).
//

import Foundation

enum DiveLogGasDisplay {
    /// 폰 전역의 '추정 종료압 없음' 센티넬과 같은 경계(공유 카드·병합·편집 프리필이 `> 1`을 쓴다).
    nonisolated static let unknownEndBarCeiling: Double = 1
    /// 재전송 병합이 `avgSAC > 0`을, 플래너가 `> 5`를 쓴다 — 표시는 0(모름)만 가린다.
    nonisolated static let unknownSACCeiling: Double = 0.1

    // v2.2 (lane A): nonisolated — 내보내기(DiveLogExport)가 메인 밖에서 같은 센티넬을 쓴다(사본을 두지 않는다).
    nonisolated static func endBarIsKnown(endBar: Double, userEntered: Bool) -> Bool {
        userEntered || endBar > unknownEndBarCeiling
    }

    static func endPressureText(endBar: Double, userEntered: Bool) -> String {
        endBarIsKnown(endBar: endBar, userEntered: userEntered) ? String(format: "%.0f bar", endBar) : "—"
    }

    static func gasUsedText(startBar: Double, endBar: Double, userEntered: Bool) -> String {
        guard endBarIsKnown(endBar: endBar, userEntered: userEntered), startBar > 0 else { return "—" }
        return String(format: "%.0f bar", max(0, startBar - endBar))
    }

    static func averageSACText(_ avgSAC: Double) -> String {
        avgSAC > unknownSACCeiling ? "\(UnitConversion.decimal(avgSAC)) L/min" : "—"
    }

    static func endPressureText(_ log: DiveLog) -> String {
        endPressureText(endBar: log.endBar, userEntered: log.pressureUserEntered == true)
    }
    static func gasUsedText(_ log: DiveLog) -> String {
        gasUsedText(startBar: log.startBar, endBar: log.endBar, userEntered: log.pressureUserEntered == true)
    }
    static func averageSACText(_ log: DiveLog) -> String { averageSACText(log.avgSAC) }
}
