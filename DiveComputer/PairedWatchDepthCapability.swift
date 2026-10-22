//
//  PairedWatchDepthCapability.swift
//  DiveComputer (iPhone)
//
//  2.2 (오너 결정 §15, 2026-09-27): 아이폰 모드 선택이 **페어링된 워치**의 수심 능력을 따른다.
//
//  판정 자체는 워치가 한다(`watch Watch App/WatchDepthCapability.swift` — 모델 식별자·CoreMotion). 아이폰은 워치가
//    applicationContext에 실어 보낸 결과(`watchDepthCapability`)를 읽기만 한다. WCSession이 받은 context를 기기에
//    보관하므로(receivedApplicationContext) 새 영속 키를 만들지 않는다 — 계정 데이터가 아니라 기기 능력이다.
//  모르면(워치 앱이 아직 한 번도 보고하지 않음·구버전 워치 앱) 막지 않는다. 워치가 시작 지점에서 같은 게이트를 다시
//    적용하므로(런처·액션 버튼·인텐트·물속 마운트·Ready), 아이폰 쪽은 안내와 1차 노출 차단일 뿐 안전 경계가 아니다.
//  원시값 문자열은 워치 enum과 같아야 한다 — PairedWatchDepthCapabilityTests가 워치 소스와 대조한다.
//

import Foundation

enum PairedWatchDepthCapability: String, Equatable {
    /// Apple Watch Ultra — 스쿠버 다이브 컴퓨터 제공.
    case fullDepth
    /// 수심계가 6 m까지(Series 10 이후 비-Ultra) — 스쿠버 미제공.
    case shallowOnly
    /// 수심계 없음 — 스쿠버 미제공.
    case noDepthGauge

    /// 워치가 applicationContext에 쓰는 키(워치 `WatchDepthCapability.contextKey`와 같은 문자열).
    static let contextKey = "watchDepthCapability"

    var offersScuba: Bool { self == .fullDepth }

    /// 받은 context에서 읽는다. 키가 없거나 모르는 값이면 nil(= 모름).
    static func from(context: [String: Any]) -> PairedWatchDepthCapability? {
        guard let raw = context[contextKey] as? String else { return nil }
        return PairedWatchDepthCapability(rawValue: raw)
    }

    // MARK: - 수신 상태의 수명(2.2 리뷰)
    //
    //  한 아이폰에 워치를 여러 대 페어링해 번갈아 쓰면 WCSession은 워치마다 따로 context를 보관하고, 전환 때
    //  sessionDidBecomeInactive → sessionDidDeactivate → 재활성화가 온다. 종전에는 값이 한 번 들어오면 지워지지 않아,
    //  Series 10을 쓰다 Ultra로 바꾸면(Ultra가 아직 보고하지 않았으면) 스쿠버 칩이 막힌 채로 남았다.

    /// 세션이 활성화될 때 — 지금 활성 워치가 보관한 context가 정답이다. 키가 없으면 '모름'(이전 워치의 값을 들고 있지 않는다).
    static func afterActivation(receivedContext: [String: Any]) -> PairedWatchDepthCapability? {
        from(context: receivedContext)
    }

    /// 같은 워치에서 새 context가 올 때 — 키가 없는 context(구버전 워치 앱)는 이미 받은 값을 지우지 않는다.
    static func afterContext(_ context: [String: Any], current: PairedWatchDepthCapability?) -> PairedWatchDepthCapability? {
        from(context: context) ?? current
    }

    /// 활성 워치가 바뀌거나(세션 비활성화) 페어링·설치가 풀렸을 때 — 모름으로 돌아간다(모름은 막지 않는다).
    static func afterWatchChange() -> PairedWatchDepthCapability? { nil }

    /// 모드 선택에서 스쿠버를 막는가 — 워치가 스쿠버를 제공하지 않는다고 **보고했을 때만**. 모르면 막지 않는다.
    static func blocksScubaSelection(_ capability: PairedWatchDepthCapability?) -> Bool {
        guard let capability else { return false }
        return !capability.offersScuba
    }
}
