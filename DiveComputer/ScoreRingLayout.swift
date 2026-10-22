//
//  ScoreRingLayout.swift
//  DiveComputer (iPhone)
//
//  AI 리포트 점수 원(히어로)의 기하 — 뷰와 테스트가 같은 값을 쓴다.
//
//  v2.1 (2026-09-22, 전체 UX/UI 점검): 원은 160pt 고정이었고 안의 글자에는 폭 제한이 없었다.
//   · 기본 글자 크기에서도 es `PUNTUACIÓN DE INMERSIÓN`, pt-BR `PONTUAÇÃO DO MERGULHO`, it `PUNTEGGIO IMMERSIONE`가
//     원 테두리를 가로질렀다 — App Store 6번 슬롯 캡처(screenshots/_capture_renewal/ip/report-*.png)에 그대로 있다.
//   · 큰 글자(XXXL)에서는 모든 언어가 넘쳤다 — de `Ausgezeichne|t`가 테두리에 잘렸다(시뮬레이터 캡처).
//  원 지름은 라벨(.caption)과 같은 비율로 커지고, 글자 묶음은 원 안쪽 지름의 일정 비율 폭 안에서 줄을 바꾼다.
//

import CoreGraphics

enum ScoreRingLayout {
    /// 기본 글자 크기의 원 지름(디자인 원안).
    static let heroBaseDiameter: CGFloat = 160
    /// 접근성 최대 크기에서도 카드(화면 폭 − 여백) 안에 들어가는 상한.
    static let heroMaxDiameter: CGFloat = 300
    /// 원 안 글자 묶음의 폭 = 안쪽 지름 × 이 비율. 묶음의 위·아래 끝(점수 숫자, 등급 행)은 중심에서 약 ±45pt라
    /// 그 높이의 현(chord) 길이가 폭보다 길어야 테두리에 닿지 않는다 — ScoreRingLayoutTests가 기본 크기에서 확인한다.
    static let innerWidthRatio: CGFloat = 0.78
    /// 접근성 크기에서 한 단어가 폭보다 긴 경우(de `TAUCHWERTUNG`)를 위한 축소 하한.
    static let labelMinimumScale: CGFloat = 0.6

    static func heroDiameter(scaled: CGFloat) -> CGFloat {
        min(max(scaled, heroBaseDiameter), heroMaxDiameter)
    }

    static func innerTextWidth(diameter: CGFloat, stroke: CGFloat) -> CGFloat {
        (diameter - stroke * 2) * innerWidthRatio
    }

    /// 중심에서 `offset`만큼 떨어진 높이에서 원 안쪽이 가로로 허용하는 폭.
    static func chord(diameter: CGFloat, stroke: CGFloat, offset: CGFloat) -> CGFloat {
        let r = diameter / 2 - stroke
        guard abs(offset) < r else { return 0 }
        return 2 * (r * r - offset * offset).squareRoot()
    }
}
