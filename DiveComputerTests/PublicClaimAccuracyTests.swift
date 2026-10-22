//
//  PublicClaimAccuracyTests.swift
//  DiveComputerTests
//
//  v2.0 (2026-09, 전체 감사 2라운드) — 앱이 **공개적으로 주장하는 것**이 코드와 맞아야 한다.
//
//  누락 비평이 지목한 공백 중 하나가 "출시 메타데이터·리뷰 노트·웹사이트가 앱이 하지 않는 일을
//  주장하는지 — 코드와 대조한 적이 없다"였다. 대조했더니 두 건이 나왔다:
//
//  P1  웹사이트가 "보수성은 GF Low/High **슬라이더**로 직접 조정합니다"라고 광고했다.
//      실제로는 ConservativeLevel 열거형의 고정 프리셋 3개(70/85 · 40/80 · 30/70)를
//      ForEach로 고르는 것이 전부이고, 임의 GF를 입력하는 UI는 저장소 어디에도 없다.
//      다이버가 자기 보수성을 세밀히 맞출 수 있다고 믿고 구매하는 항목이다.
//
//  P2  앱스토어 문구·심사 안내가 "60Hz 부드러운 디지털 컴파스"라고 적었다.
//      실제 보간 타이머는 CompassManager.startDisplayLink의 `1.0 / 30.0` = 30 Hz다.
//
//  이 테스트는 문구 파일과 코드를 **함께** 읽어 대조한다 — 한쪽만 고치면 실패한다.
//

import XCTest
@testable import DiveComputer

final class PublicClaimAccuracyTests: XCTestCase {

    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }
    private func text(_ rel: String) -> String? {
        try? String(contentsOf: repoRoot.appendingPathComponent(rel), encoding: .utf8)
    }

    /// P1. GF는 프리셋 선택이지 슬라이더가 아니다 — 공개 문구가 그렇게 말해야 한다.
    func testP1_websiteDoesNotAdvertiseAGradientFactorSlider() throws {
        guard let site = text("website/products/divecore.html") else {
            return XCTFail("website/products/divecore.html을 읽지 못했다")
        }
        XCTAssertFalse(site.contains("GF Low/High 슬라이더"),
                       "웹사이트가 존재하지 않는 GF 슬라이더를 광고한다")
        XCTAssertFalse(site.contains("GF Low/High sliders"),
                       "웹사이트(영문)가 존재하지 않는 GF 슬라이더를 광고한다")
    }

    /// P1b. 전제 — 코드에는 여전히 고정 프리셋 3개뿐이다(슬라이더가 생기면 문구를 되돌려야 한다).
    func testP1b_conservatismIsStillThreeFixedPresets() {
        XCTAssertEqual(ConservativeLevel.allCases.count, 3,
                       "보수성 프리셋 개수가 바뀌었다 — 공개 문구를 함께 재검토할 것")
        let pairs = ConservativeLevel.allCases.map { "\(Int($0.gfLow * 100))/\(Int($0.gfHigh * 100))" }.sorted()
        XCTAssertEqual(pairs, ["30/70", "40/80", "70/85"],
                       "GF 프리셋 조합이 바뀌었다 — 웹사이트 문구의 숫자를 함께 갱신할 것: \(pairs)")
    }

    /// P2. 컴파스 보간 레이트 주장이 실제 타이머와 일치해야 한다.
    func testP2_compassRateClaimMatchesTheTimer() throws {
        guard let compass = text("watch Watch App/CompassManager.swift") else {
            return XCTFail("CompassManager.swift를 읽지 못했다")
        }
        XCTAssertTrue(compass.contains("withTimeInterval: 1.0 / 30.0"),
                      "보간 타이머 주기가 바뀌었다 — 공개 문구의 Hz 표기를 함께 갱신할 것")

        for rel in ["APPSTORE_COPY_CLEAN.md", "review-materials/DiveCore-심사안내-한국어.html"] {
            guard let t = text(rel) else { continue }
            XCTAssertFalse(t.contains("60Hz"),
                           "\(rel)이 60Hz를 주장한다 — 실제 보간 타이머는 30Hz(1.0/30.0)다")
        }
    }
}
