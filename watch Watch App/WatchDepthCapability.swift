//
//  WatchDepthCapability.swift
//  watch Watch App
//
//  2.2 (오너 결정 §15, 2026-09-27) — **스쿠버 다이브 컴퓨터 모드는 Apple Watch Ultra에서만 제공한다.**
//
//  Series 10 이후의 비-Ultra 워치는 수심계가 있지만 6 m까지다. 그런 워치에서 이 앱의 스쿠버 경로는 그대로 열렸다:
//  CoreMotion이 있으면 하드웨어 감지(`DiveSensorManager.checkDeviceCapabilities`)를 통과하고, Ready·다이브가 시작되고,
//  40 m 눈금의 계기판이 뜬다. 그런데 6 m 아래의 수심은 오지 않는다 — NDL·천장·상승 경보가 6 m에 멈춘 수심으로 돈다.
//  그래서 스쿠버를 **새로 여는** 모든 지점이 이 판정을 묻는다: 런처 START 카드, 온보딩·설정의 모드 선택, 액션 버튼·
//  Siri·단축어(DivingIntent·ForceDiveIntent → `.ForceDiveStart`), 물속 자동 마운트, 로그북의 다이빙 시작, `enterReadyMode`.
//  아이폰 모드 선택은 이 결과를 applicationContext(`contextKey`)로 받는다(PairedWatchDepthCapability.swift).
//  **진행 중인 상태는 끊지 않는다** — 다이브·Ready·센서 상실 hold·수중 재부팅 복구·프리다이브 세션은 이 게이트를 거치지 않는다.
//  프리다이빙(STA·DYN·얕은 수심 종목)의 가용성은 바꾸지 않는다(오늘 동작하는 곳에서 그대로 동작).
//
//  ── 판정 근거(출처) ───────────────────────────────────────────────────────────────────────────
//  · Apple 개발자 문서 "Accessing submersion data"·`CMWaterSubmersionManager.waterSubmersionAvailable`:
//    "On Apple Watch Ultra, the system sets waterSubmersionAvailable to true. On all other devices and in Simulator,
//    the system sets it to false." — 그러나 같은 Apple의 사용자 지원 문서(support.apple.com/guide/watch/apd9073c83d6)는
//    "Apple Watch Series 10 and later: 6 meters", "third-party app … dive computer at depths of 6 meters or less for
//    Apple Watch Series 10 and later (excluding Apple Watch SE 3), and 40 meters or less for Apple Watch Ultra models"라고
//    적는다. 두 문서가 어긋나므로 **이 값만으로 Ultra를 가르지 않는다**(Series 10에서 true일 수 있다).
//  · `CMWaterSubmersionManager.maximumDepth`: "To access data for dives with a maximum depth of 6 m, add the Shallow Depth
//    and Pressure capability … To enable a maximum depth of 40 m, you must apply for the full Submerged Depth and Pressure
//    entitlement." — 이 앱은 shallow 엔타이틀먼트라 **Ultra에서도 6 m**를 보고한다(WaterSubmersionManager 로그). 그래서
//    maximumDepth도 지금은 Ultra를 가르지 못한다. 전체 엔타이틀먼트 뒤 표에 없는 모델의 `cmMaximumDepthMeters > 6.5`를
//    Ultra 증거로 받는 경로가 있지만 **꺼져 있다**(`cmMaximumDepthEvidenceEnabled`, 2.2 리뷰) — '6 m 하드웨어는 계속 6 m를
//    보고한다'는 가정이 실기기로 확인되기 전에는, 그 값이 엔타이틀먼트 한계(40 m)일 수 있어 6 m 기기에 스쿠버를 열 수 있다.
//  · 하드웨어 모델 식별자(`uname().machine`, 시뮬레이터는 SIMULATOR_MODEL_IDENTIFIER): Xcode 26.6 CoreSimulator 기기
//    프로필(/Library/Developer/CoreSimulator/Profiles/DeviceTypes/*.simdevicetype의 modelIdentifier — Apple 배포물)과
//    EveryMac 식별자 표로 대조했다. Ultra = Watch6,18(Ultra) · Watch7,5(Ultra 2) · Watch7,12(Ultra 3) · Watch8,1(Ultra 4).
//    6 m = Series 10 Watch7,8–7,11 · Series 11 Watch7,17–7,20 · Series 12 Watch8,2–8,5. 수심계 없음 = SE 3(Watch7,13–7,16)·
//    Series 9 이하(지원 문서: "Not available on Apple Watch SE 3 and Apple Watch Series 9").
//  ── 표에 없는 모델 ────────────────────────────────────────────────────────────────────────
//  표에 없는 새 모델은 **스쿠버를 제공하지 않는 쪽**으로 둔다(수심 하드웨어가 있으면 shallowOnly). 40 m UI를 6 m 기기에
//  여는 것이 부상 방향이고, 새 Ultra에서 스쿠버가 잠시 닫히는 것은 제품 문제다 — 새 기종이 나오면 표에 한 줄을 더한다
//  (WatchDepthCapabilityTests가 표를 고정한다). CM maximumDepth로 그 공백을 메우는 경로는 실기기 확인 전까지 꺼져 있다.
//

import Foundation
#if canImport(CoreMotion)
import CoreMotion
#endif

enum WatchDepthCapability: String, Equatable, Sendable, CaseIterable {
    /// Apple Watch Ultra — 수심계 40 m. 스쿠버 다이브 컴퓨터 제공.
    case fullDepth
    /// 수심계가 6 m까지(Series 10 이후 비-Ultra, 표에 없는 수심 하드웨어). 스쿠버 미제공.
    case shallowOnly
    /// 수심계 없음. 스쿠버 미제공(STA·DYN은 수심 없이 동작).
    case noDepthGauge

    /// 스쿠버 다이브 컴퓨터를 제공하는가.
    var offersScuba: Bool { self == .fullDepth }

    /// 아이폰에 보내는 applicationContext 키 — 아이폰 `PairedWatchDepthCapability.contextKey`와 같은 문자열.
    static let contextKey = "watchDepthCapability"

    // MARK: - 모델 표

    //  식별자마다 출처(2.2 리뷰, 2026-09-27 재확인):
    //   [SIM] = Xcode 26.6 CoreSimulator 기기 프로필의 modelIdentifier(Apple 배포물, 크기당 식별자 하나만 싣는다).
    //   [EM]  = EveryMac 모델별 사양 페이지 / 'All Current Apple Watch' 표(제3자 자료 — 실기기 확인 대상).
    //   [SIM]에 없는 식별자는 실기기 `uname` 확인 목록에 올라 있다(Watch7,10·7,11·7,19·7,20·8,2·8,5).
    //   Series 12의 42 mm는 시뮬레이터가 셀룰러 식별자(8,4)를 쓰고 46 mm는 GPS 식별자(8,3)를 쓴다 — [EM] 표와 합치면
    //   8,2 = 42 mm GPS · 8,3 = 46 mm GPS · 8,4 = 42 mm 셀룰러 · 8,5 = 46 mm 셀룰러다.

    static let ultraModelIdentifiers: Set<String> = [
        "Watch6,18",   // Apple Watch Ultra             [SIM]
        "Watch7,5",    // Apple Watch Ultra 2           [SIM]
        "Watch7,12",   // Apple Watch Ultra 3           [SIM]
        "Watch8,1",    // Apple Watch Ultra 4           [SIM][EM] (셀룰러 전용 — 모든 변형이 8,1)
    ]

    /// 표에 있는 6 m 기종은 CM 보고보다 표가 우선이다. 잘못 들어간 항목의 비용은 '스쿠버가 닫힘'(보수 방향)이고,
    ///   빠진 항목은 '표에 없는 모델' 규칙(스쿠버 미제공)으로 떨어진다 — 어느 쪽도 6 m 기기에 스쿠버를 열지 않는다.
    static let shallowDepthModelIdentifiers: Set<String> = [
        // Series 10
        "Watch7,8",    // 42 mm GPS                     [SIM]
        "Watch7,9",    // 46 mm GPS                     [SIM]
        "Watch7,10",   // 42 mm 셀룰러                   [EM]
        "Watch7,11",   // 46 mm 셀룰러                   [EM]
        // Series 11
        "Watch7,17",   // 42 mm GPS                     [SIM][EM]
        "Watch7,18",   // 46 mm GPS                     [SIM]
        "Watch7,19",   // 42 mm 셀룰러                   [EM]
        "Watch7,20",   // 46 mm 셀룰러                   [EM]
        // Series 12
        "Watch8,2",    // 42 mm GPS                     [EM]
        "Watch8,3",    // 46 mm GPS                     [SIM][EM]
        "Watch8,4",    // 42 mm 셀룰러                   [SIM][EM]
        "Watch8,5",    // 46 mm 셀룰러                   [EM]
    ]

    /// CM `maximumDepth`가 이 값을 넘으면 40 m 보고다(shallow 엔타이틀먼트는 어느 기기에서나 6 m를 보고한다).
    static let cmFullDepthThresholdMeters: Double = 6.5

    /// 표에 없는 모델에서 CM `maximumDepth` > 6.5 m를 40 m 하드웨어의 증거로 받는가 — **꺼져 있다**(2.2 리뷰, 2026-09-27).
    ///   '6 m 하드웨어는 전체 엔타이틀먼트를 받아도 6 m를 보고한다'는 가정은 문서 해석일 뿐 확인된 적이 없다. 그 값이
    ///   하드웨어 한계가 아니라 엔타이틀먼트 한계(40 m)라면, 엔타이틀먼트를 받는 순간 표에 없는 새 비-Ultra 모델에서 40 m
    ///   스쿠버 계기가 열리고 6 m에서 멈춘 수심으로 NDL·천장·상승 경보가 돈다(오너 결정 §15가 금지한 바로 그 상태).
    ///   켜는 조건(오너): 전체 엔타이틀먼트 승인 뒤 실제 Series 10/11/12에서 maximumDepth가 6 m로 남는 것을 확인했을 때.
    ///   그 전까지 표에 없는 모델은 CM 값과 관계없이 스쿠버를 제공하지 않는다.
    static let cmMaximumDepthEvidenceEnabled = false

    // MARK: - 판정(순수)

    /// - Parameters:
    ///   - modelIdentifier: `Watch7,12` 같은 하드웨어 식별자(모르면 nil).
    ///   - submersionAvailable: `CMWaterSubmersionManager.waterSubmersionAvailable`.
    ///   - cmMaximumDepthMeters: 이 프로세스에서 CM이 보고한 maximumDepth(아직 없으면 nil).
    ///   - cmDepthEvidenceEnabled: 표에 없는 모델에서 CM 보고를 40 m 증거로 받는가 — 기본은 정적 게이트(꺼짐).
    static func classify(modelIdentifier: String?,
                         submersionAvailable: Bool,
                         cmMaximumDepthMeters: Double?,
                         cmDepthEvidenceEnabled: Bool = cmMaximumDepthEvidenceEnabled) -> WatchDepthCapability {
        if let id = modelIdentifier {
            if ultraModelIdentifiers.contains(id) { return .fullDepth }
            // 표의 6 m 기종은 CM 보고보다 표가 우선이다(6 m 하드웨어가 40 m를 보고할 수는 없다 — 보고한다면 믿지 않는다).
            if shallowDepthModelIdentifiers.contains(id) { return .shallowOnly }
        }
        if cmDepthEvidenceEnabled, let m = cmMaximumDepthMeters, m.isFinite, m > cmFullDepthThresholdMeters { return .fullDepth }
        return submersionAvailable ? .shallowOnly : .noDepthGauge
    }

    /// 새 스쿠버 다이브를 여는 경로가 묻는 한 가지 — 스쿠버가 아니면 언제나 허용(프리다이빙은 이 게이트와 무관).
    static func scubaStartAllowed(mode: DiveMode, capability: WatchDepthCapability) -> Bool {
        mode != .scuba || capability.offersScuba
    }

    /// DiveMainView가 스쿠버 모드로 떴는데 이 워치가 스쿠버를 제공하지 않고, 살아 있는 스쿠버 상태(다이브·Ready·hold·
    ///   수중 복구)가 없으면 닫는다 — 런처의 설명 카드로 돌아간다. 살아 있는 상태가 있으면 **절대 닫지 않는다**.
    static func closesIdleScubaView(mode: DiveMode, capability: WatchDepthCapability, liveScubaState: Bool) -> Bool {
        mode == .scuba && !capability.offersScuba && !liveScubaState
    }

    // MARK: - 런타임 입력

    /// 이 프로세스에서 CM이 보고한 maximumDepth(m). 비영속 — WaterSubmersionManager가 매니저를 만들 때 채운다.
    ///   `cmMaximumDepthEvidenceEnabled`가 꺼져 있는 동안 판정을 바꾸지 않는다(실기기 확인 때 로그로 읽는 값).
    static var observedCMMaximumDepthMeters: Double?

    /// 하드웨어 모델 식별자. 시뮬레이터는 Mac의 아키텍처를 돌려주므로 SIMULATOR_MODEL_IDENTIFIER를 쓴다.
    static var modelIdentifier: String? {
        #if targetEnvironment(simulator)
        if let sim = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"], !sim.isEmpty {
            return sim
        }
        #endif
        // 아이폰 FeedbackView.deviceInfo와 같은 읽기(uname은 POSIX — 필수 사유 API가 아니다).
        var info = utsname()
        guard uname(&info) == 0 else { return nil }
        let machine = Mirror(reflecting: info.machine).children.reduce("") { id, element in
            guard let value = element.value as? Int8, value != 0 else { return id }
            return id + String(UnicodeScalar(UInt8(value)))
        }
        return machine.isEmpty ? nil : machine
    }

    static var submersionAvailable: Bool {
        #if canImport(CoreMotion) && os(watchOS)
        return CMWaterSubmersionManager.waterSubmersionAvailable
        #else
        return false
        #endif
    }

    /// 이 워치의 현재 판정. DEBUG 빌드는 `-DiveCoreDepthCapability shallowOnly`(fullDepth·noDepthGauge)로 덮어써
    ///   Ultra 시뮬레이터에서 6 m 기종 화면을 캡처할 수 있다.
    static var current: WatchDepthCapability {
        #if DEBUG
        if let raw = UserDefaults.standard.string(forKey: "DiveCoreDepthCapability"),
           let forced = WatchDepthCapability(rawValue: raw) {
            return forced
        }
        #endif
        return classify(modelIdentifier: modelIdentifier,
                        submersionAvailable: submersionAvailable,
                        cmMaximumDepthMeters: observedCMMaximumDepthMeters)
    }
}
