//
//  ZHL16C.swift
//  watch Watch App
//
//  Bühlmann ZHL-16C 질소 계수 테이블 — 감압 모델의 유일한 상수 소스.
//
//  v1.1.7 (2026-09 구조 정리): 이 테이블은 DiveMainView.swift(8,377줄 SwiftUI View) 안에
//    선언되어 있었다. 감압 모델의 근간이 되는 상수가 화면 파일에 묻혀 있으면
//    (a) 어디가 단일 소스인지 코드에서 드러나지 않고,
//    (b) DecoEngineGoldenTests가 "DiveMainView.swift L60-77의 표를 그대로 복사"한다고
//        주석에 적어야 하며(실제로 그렇게 적혀 있다),
//    (c) 뷰 파일을 편집하다 상수를 건드릴 위험이 생긴다.
//    파일 이동일 뿐 값·접근수준·동작은 전혀 바뀌지 않았다.
//

import Foundation

#if os(watchOS)

// MARK: - Bühlmann ZHL-16C (N2 only) + Gradient Factors
// NOTE: "Working model", NOT validated for life safety use.

struct ZHL16C_N2 {
    // Half-times (min) & a/b for N2
    // v1.2 (2026-06 audit N2, P0): a[] 를 출판 ZH-L16C 값으로 교체 — 표기(ZHL-16C)와 실제 계수 일치.
    //    이전 a[] 는 구획 5–15에서 이론값 ZH-L16A(2·t^(-1/3): 0.6667, 0.5933, …)였다.
    //    A 는 C 보다 허용 과포화가 커서(덜 보수적) 얕은 수심(~10–17 m, 느린 구획 지배)에서
    //    출하 GF 로도 NDL 이 과대했다(해석해: 12 m GF40/80 에서 A 167분 — US Navy 40fsw
    //    163분을 초과 — vs C 123분). 교체분(구획 5–15: 0.6200, 0.5043, 0.4410, 0.4000,
    //    0.3750, 0.3500, 0.3295, 0.3065, 0.2835, 0.2610, 0.2480)은 Bühlmann «Tauchmedizin»
    //    4. Aufl. 1995 / Subsurface deco.c buehlmann_N2_a / OSTC 펌웨어와 일치하며,
    //    a 가 전 구획에서 같거나 작아지므로 NDL 단축·감압 연장 — 전면 보수화(안전 방향).
    //    half-time/b[] 는 A/C 공통 출판값 그대로. 구획 1은 의도적 비표준 하이브리드 —
    //    half-time 4.0(변형 1) + a/b 1.1696/0.5578(변형 1b 계수). 표준 두 변형
    //    (1: 4.0/1.2599/0.5050, 1b: 5.0/1.1696/0.5578) 각각보다 같거나 보수적임을
    //    DecoEngineGoldenTests.testGolden11 이 해석해로 증명·고정한다(회귀 시 빌드 실패).
    //    구획 16(635분)은 A=C=0.2327.
    //    동기 교체: DecoEngineGoldenTests.swift 기준사본·testGolden09(12/15 m 추가)·
    //    testGolden10 밴드(C 기준 재산정).
    //    v1.1.7 (2026-09 감사): '동기 교체' 목록에 있던 DivePlannerView 6구획 서브셋은 존재하지 않는다 —
    //    iPhone 플래너는 PADI RDP 테이블(RDPTable.swift)로 전면 교체됐고 ZHL 계수를 갖지 않는다.
    nonisolated static let halfTimes: [Double] = [
        4.0, 8.0, 12.5, 18.5, 27.0, 38.3, 54.3, 77.0,
        109.0, 146.0, 187.0, 239.0, 305.0, 390.0, 498.0, 635.0
    ]

    nonisolated static let a: [Double] = [
        1.1696, 1.0, 0.8618, 0.7562, 0.6200, 0.5043, 0.4410, 0.4000,
        0.3750, 0.3500, 0.3295, 0.3065, 0.2835, 0.2610, 0.2480, 0.2327
    ]

    nonisolated static let b: [Double] = [
        0.5578, 0.6514, 0.7222, 0.7825, 0.8126, 0.8434, 0.8693, 0.8910,
        0.9092, 0.9222, 0.9319, 0.9403, 0.9477, 0.9544, 0.9602, 0.9653
    ]
}

#endif
