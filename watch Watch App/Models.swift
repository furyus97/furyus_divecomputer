//
//  Models.swift
//  Shared models for DiveComputer (Watch copy)
//
//  These types must stay in sync with DiveComputer/Models.swift
//

import Foundation
import CoreGraphics
import SwiftUI

// MARK: - Settings Models

/// 해수/담수 선택 — 수심 밀도 보정에 사용
enum DiveWaterType: String, Codable, CaseIterable {
    case saltwater = "saltwater"   // 바다 (해수 밀도 1.025)
    case freshwater = "freshwater" // 수영장/담수 (밀도 1.000)

    var localizedName: String {
        switch self {
        case .saltwater:
            return "water_type.saltwater".localized
        case .freshwater:
            return "water_type.freshwater".localized
        }
    }

    /// 밀도 계수 (DepthFilter에서 사용)
    var density: Double {
        switch self {
        case .saltwater: return 1.025
        case .freshwater: return 1.000
        }
    }
}

/// 최상위 다이브 모드. 앱 전역 분기는 scuba/freedive 이분법으로 단순화하고,
/// 프리다이빙 세부 종목(수심/정적/다이나믹)은 FreediveDiscipline로 분리한다.
/// v1.2 (2026-06): 프리다이빙 모드 추가 (Phase 0 — enum 기반).
enum DiveMode: String, Codable, CaseIterable {
    case scuba = "scuba"
    case freedive = "freedive"

    var localizedName: String {
        switch self {
        case .scuba:    return "dive_mode.scuba".localized
        case .freedive: return "dive_mode.freedive".localized
        }
    }

    var isFreedive: Bool { self == .freedive }
}

/// v1.2: 프리다이빙 세부 종목 (diveMode == .freedive 일 때만 의미).
/// - depth: 수심(바다) — CMWaterSubmersionManager 수심 센서 기반. 세부 스타일(CWT/CWTB/FIM)은
///   FreediveSettings.depthStyle 태그로 구분(감지 흐름은 동일 — 수심 기반 자동).
/// - staticApnea(STA): 정적 호흡정지 — 시간만 (수심 센서 미사용)
/// - dynamicApnea(DYN): 다이나믹(핀) — 시간 + 거리(풀길이×랩 실측 입력)
/// - dynamicNoFins(DNF): 다이나믹 노핀 — DYN과 동일 흐름, 종목 태그만 구분
nonisolated enum FreediveDiscipline: String, Codable, CaseIterable {
    case depth = "depth"
    case staticApnea = "static"
    case dynamicApnea = "dynamic"
    case dynamicNoFins = "dnf"      // v2.0: DNF — 수동 타이머 + 랩 거리 (DYN과 동일 감지 흐름)

    var localizedName: String {
        switch self {
        case .depth:         return "freedive.discipline.depth".localized
        case .staticApnea:   return "freedive.discipline.static".localized
        case .dynamicApnea:  return "freedive.discipline.dynamic".localized
        case .dynamicNoFins: return "freedive.discipline.dnf".localized
        }
    }

    /// 수심 센서를 사용하는 종목인지 (STA/DYN/DNF는 미사용)
    var usesDepthSensor: Bool { self == .depth }

    /// 수동 타이머 + 랩 거리 기록을 쓰는 다이나믹 계열(DYN/DNF)인지
    var isDynamicFamily: Bool { self == .dynamicApnea || self == .dynamicNoFins }

    /// 로그(DiveLog.freediveDiscipline)에 기록할 종목 태그. 수심 종목은 depthStyle(CWT/CWTB/FIM)로 세분.
    func logTag(depthStyle: FreediveDepthStyle) -> String {
        switch self {
        case .depth:         return depthStyle.rawValue
        case .staticApnea:   return "STA"
        case .dynamicApnea:  return "DYN"
        case .dynamicNoFins: return "DNF"
        }
    }
}

/// v2.0: 수심 종목 세부 스타일 태그 — 감지/화면 흐름은 동일(수심 기반 자동), 기록·표시용 구분만.
/// - CWT: 콘스턴트 웨이트(핀) / CWTB: 콘스턴트 웨이트 바이핀 / FIM: 프리 이머전(로프)
nonisolated enum FreediveDepthStyle: String, Codable, CaseIterable {
    case cwt = "CWT"
    case cwtb = "CWTB"
    case fim = "FIM"

    var localizedName: String {
        switch self {
        case .cwt:  return "freedive.style.cwt".localized
        case .cwtb: return "freedive.style.cwtb".localized
        case .fim:  return "freedive.style.fim".localized
        }
    }
}

/// v1.2: 프리다이빙 설정 (알람 임계값·목표). ⚠️ 임계값은 Ultra 실수중 데이터로 튜닝 필요.
nonisolated struct FreediveSettings: Codable {
    var targetDepth: Double = 30.0                  // m — 수심 종목 목표 도달 알람
    var maxDiveTime: Int = 180                      // s — 잠수시간 한계 알람
    var surfaceIntervalMultiplier: Double = 2.0     // 수면휴식 권장 = 직전 잠수시간 × 배수
    var minSurfaceInterval: Int = 120               // s — 수면휴식 하한
    var staTargetTime: Int = 180                    // s — 정적(STA) 목표 시간
    // v1.1.7 (2026-09, 출시 감사): 단위는 **dynPoolLengthIsYards를 따른다**(dynPoolLength와 동일 계약).
    //   야드 풀 다이버가 세는 숫자는 야드이고, 이 값은 표시 전용이라 환산이 필요 없다. 종전에는 모든
    //   표시부가 "m"을 하드코딩해, 25 yd 풀 사용자에게 목표만 미터로 적혀 있었다.
    var dynTargetDistance: Int = 75                 // 목표 거리 — 단위는 풀 단위(m 또는 yd), 표시 전용(로그 저장 금지)
    // v2.0 (P0): 정보성 빠른 상승 알림 — 기본 OFF. 블랙아웃은 상승속도로 감지 불가(DAN)하고 이전
    //   임계값은 정상 상승에도 오발했다. 안전 전문가 검증 전 opt-in 전용(FreediveThresholds 재설계 주석).
    var enableBlackoutWarning: Bool = false
    var enableSurfaceIntervalWarning: Bool = true   // 수면휴식 부족 경고(해제 가능)
    var enableTargetAlarm: Bool = true              // 목표 도달 알림
    var depthStyle: FreediveDepthStyle = .cwt       // v2.0: 수심 종목 세부 스타일 태그(CWT/CWTB/FIM)
    var dynPoolLength: Int = 25                     // v2.0: m — DYN/DNF 풀 길이(거리 = 길이 × 랩)
    var dynPoolLengthIsYards: Bool = false          // v2.0 (UX): 야드 풀 — 길이 단위가 yd(기록은 m 환산: 1yd=0.9144m)

    // 2.2 (2026-09, 프리다이빙 알림): 정보성 알림 세 가지 — **전부 기본 OFF.** 진동 + 짧은 배너뿐이다
    //   (모달 없음, 워터락 중 탭 불필요, 블랙아웃 감지 주장 없음). 언제 울릴지·중복 제거·잠수별 리셋은
    //   워치 `FreediveAlertPolicy`(순수 함수, 표 테스트)가 정한다. 목표 수심 알림은 기존 enableTargetAlarm이다.
    //   이 파일은 아이폰/워치 사본이 있다 — 필드·기본값·디코드를 양쪽에 똑같이 둔다(WC 설정 동기화).
    var enableDepthIntervalAlert: Bool = false      // 수심 종목: 하강 중 N m마다(잠수당 간격별 1회)
    var depthIntervalMeters: Double = 10.0          // m — 저장은 미터. 아이폰 스테퍼는 표시 단위 격자로 스냅
    var enableDiveTimeAlert: Bool = false           // 모든 종목: 잠수(수중) 중 N초마다
    var diveTimeIntervalSec: Int = 30               // s
    var enableRestTimeAlert: Bool = false           // 모든 종목: 수면 휴식 타이머가 설정 시간에 닿으면 1회
    var restTimeAlertSec: Int = 120                 // s — 권장 휴식이 아니라 사용자 타이머(휴식 부족 경고는 불변)

    // MARK: - Backward-compatible Codable
    // v1.1.2 (2026-06): 마이그레이션 안전 디코드. 합성 Codable은 향후 필드 추가 시
    //   구버전 블롭(해당 키 없음)에서 throw → AppSettings.decodeIfPresent로 전파되어
    //   설정 전체가 초기화(보수성/노플라이/알람 사용자값 유실)되던 문제 방지.
    //   WatchDisplayConfig/AppSettings와 동일하게 필드별 decodeIfPresent ?? 기본값 사용.
    private enum CodingKeys: String, CodingKey {
        case targetDepth, maxDiveTime, surfaceIntervalMultiplier, minSurfaceInterval
        case staTargetTime, dynTargetDistance
        case enableBlackoutWarning, enableSurfaceIntervalWarning, enableTargetAlarm
        case depthStyle, dynPoolLength, dynPoolLengthIsYards   // v2.0
        case enableDepthIntervalAlert, depthIntervalMeters     // 2.2 프리다이빙 알림
        case enableDiveTimeAlert, diveTimeIntervalSec
        case enableRestTimeAlert, restTimeAlertSec
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.targetDepth = try container.decodeIfPresent(Double.self, forKey: .targetDepth) ?? 30.0
        self.maxDiveTime = try container.decodeIfPresent(Int.self, forKey: .maxDiveTime) ?? 180
        self.surfaceIntervalMultiplier = try container.decodeIfPresent(Double.self, forKey: .surfaceIntervalMultiplier) ?? 2.0
        self.minSurfaceInterval = try container.decodeIfPresent(Int.self, forKey: .minSurfaceInterval) ?? 120
        self.staTargetTime = try container.decodeIfPresent(Int.self, forKey: .staTargetTime) ?? 180
        self.dynTargetDistance = try container.decodeIfPresent(Int.self, forKey: .dynTargetDistance) ?? 75
        self.enableBlackoutWarning = try container.decodeIfPresent(Bool.self, forKey: .enableBlackoutWarning) ?? false   // v2.0 (P0): 기본 OFF
        self.enableSurfaceIntervalWarning = try container.decodeIfPresent(Bool.self, forKey: .enableSurfaceIntervalWarning) ?? true
        self.enableTargetAlarm = try container.decodeIfPresent(Bool.self, forKey: .enableTargetAlarm) ?? true
        // v2.0: 미지의 rawValue(향후 케이스)에도 throw하지 않게 try? — 필드 하나가 설정 전체를 무너뜨리지 않도록.
        self.depthStyle = (try? container.decodeIfPresent(FreediveDepthStyle.self, forKey: .depthStyle)) ?? .cwt
        self.dynPoolLength = try container.decodeIfPresent(Int.self, forKey: .dynPoolLength) ?? 25
        self.dynPoolLengthIsYards = try container.decodeIfPresent(Bool.self, forKey: .dynPoolLengthIsYards) ?? false   // v2.0 (UX)
        // 2.2: 구버전 블롭(키 없음)은 기본값 = 꺼짐. 필드 하나가 설정 전체를 무너뜨리지 않게 try?로 받는다.
        self.enableDepthIntervalAlert = (try? container.decodeIfPresent(Bool.self, forKey: .enableDepthIntervalAlert)) ?? false
        self.depthIntervalMeters = (try? container.decodeIfPresent(Double.self, forKey: .depthIntervalMeters)) ?? 10.0
        self.enableDiveTimeAlert = (try? container.decodeIfPresent(Bool.self, forKey: .enableDiveTimeAlert)) ?? false
        self.diveTimeIntervalSec = (try? container.decodeIfPresent(Int.self, forKey: .diveTimeIntervalSec)) ?? 30
        self.enableRestTimeAlert = (try? container.decodeIfPresent(Bool.self, forKey: .enableRestTimeAlert)) ?? false
        self.restTimeAlertSec = (try? container.decodeIfPresent(Int.self, forKey: .restTimeAlertSec)) ?? 120
    }
}

/// v1.2: 프리다이빙 세션 내 개별 잠수 1회 (세션 = 여러 서브잠수 + 수면휴식)
nonisolated struct FreediveSubDive: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var index: Int                          // 세션 내 잠수 번호 (1부터)
    var maxDepth: Double                     // m (STA는 0)
    var duration: TimeInterval              // 호흡정지/잠수 시간 (s)
    var surfaceIntervalBefore: TimeInterval // 직전 수면휴식 (s, 첫 잠수는 0)
    /// m — DYN/DNF 실측 거리(풀길이 × 랩, 사용자가 랩 입력 시). ⚠️ 설정 '목표 거리'를 여기 저장하지 말 것.
    var distance: Double? = nil
    var minHR: Int? = nil
    /// v1.2: 잠수 수심 프로파일 — 1Hz 수심 샘플(m). index = 잠수 시작 후 초. STA(수심 미사용)는 nil.
    var depthSamples: [Double]? = nil
    /// 센서 손실/강제 종료로 마감된 불완전 잠수(정상 수면 복귀 아님). nil/false=정상, true=불완전.
    /// 정상 기록과 구분 표시용 — 옵셔널이라 기존 로그/디코드 하위호환.
    var incomplete: Bool? = nil
    // v2.0: 실제 시작/종료 시각(wall-clock) — 절대 시각 보존(합산-추정 금지). 옵셔널 = 구 로그 하위호환.
    var startedAt: Date? = nil
    var endedAt: Date? = nil
    // v2.0: DYN/DNF 랩 기록 — distance = poolLength × lapCount (사용자 입력). 미입력 시 전부 nil.
    var lapCount: Int? = nil
    var poolLength: Double? = nil           // m — 기록 당시 풀 길이(설정 변경과 무관하게 보존)
    /// v1.1.7 (2026-09, 출시 감사): 기록 당시 풀 단위가 야드였는지. **거리·풀길이는 항상 m로 저장**하고
    ///   이 플래그로 표시할 때만 되돌린다. 종전에는 25 yd 풀이 22.86 m로 저장돼 아이폰에서
    ///   "3 laps x 22m"로 잘려 보였다 — 다이버가 센 숫자(3 x 25 yd = 75 yd)와 다른 값이다.
    ///   옵셔널이라 구 로그는 nil = 미터로 해석(하위호환).
    var poolIsYards: Bool? = nil
    // depthSamples 가운데 새 측정 없이 반복된 초의 index(오름차순). 워치는 매초 화면의 수심을 남기므로, 측정이 한동안
    // 도착하지 않으면 마지막 측정이 반복된다 — 그 초는 측정이 아니다. 없거나 구 로그면 nil.
    var heldSampleIndices: [Int]? = nil
}

/// v2.0 (2026-09, 사용성 감사 — 오너 결정): 다이버가 다이빙 중 액션 버튼으로 찍는 지점 표시.
///
/// 워터락이 켜지면 액션 버튼이 유일하게 작동하는 물리 조작이고, 종전에는 이 버튼이
/// 메모리 디버그 로그에만 한 줄을 남겼다 — 햅틱은 오지만 어디에도 저장되지 않아
/// 다이버가 표시해 둔 순간을 나중에 볼 방법이 없었다. 이제 로그에 남는다.
///
/// 좌표는 담지 않는다(수중 GPS는 없다). 시간과 수심만 — 그것이 실제로 관측된 값이다.
nonisolated struct DiveMarker: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    /// 다이빙 시작으로부터의 경과 시간(초).
    var seconds: TimeInterval
    /// 그 시각의 수심(m). 표시 단위 변환은 화면이 한다.
    var depth: Double
}

/// Gradient Factor 보수성 레벨
/// - low: GF 70/85 — 가장 관대 (aggressive), 숙련 다이버용
/// - normal: GF 40/80 — 중간 보수성
/// - high: GF 30/70 — 가장 보수적 (conservative), 안전 우선
enum ConservativeLevel: String, Codable, CaseIterable {
    case low = "0 (70/85)"
    case normal = "40/80"
    case high = "30/70"

    var gfLow: Double {
        switch self {
        case .low: return 0.70
        case .normal: return 0.40
        case .high: return 0.30
        }
    }

    var gfHigh: Double {
        switch self {
        case .low: return 0.85
        case .normal: return 0.80
        case .high: return 0.70
        }
    }

    /// UI에 표시할 레이블 (GF low/high 값과 의미를 명확히)
    var displayName: String {
        switch self {
        case .low:
            return "GF 70/85 (\("conservative.aggressive".localized))"
        case .normal:
            return "GF 40/80 (\("conservative.moderate".localized))"
        case .high:
            return "GF 30/70 (\("conservative.safe".localized))"
        }
    }

    /// 사용자 친화적 로컬라이즈 라벨: "보수적" / "표준" / "공격적"
    var localizedLabel: String {
        switch self {
        case .high: return "conservative.conservative".localized
        case .normal: return "conservative.standard".localized
        case .low: return "conservative.aggressive".localized
        }
    }

    /// SF Symbol 아이콘
    var iconName: String {
        switch self {
        case .high: return "shield.fill"
        case .normal: return "scale.3d"
        case .low: return "bolt.fill"
        }
    }

    /// 짧은 설명문
    var localizedDescription: String {
        switch self {
        case .high: return "conservative.conservative_desc".localized
        case .normal: return "conservative.standard_desc".localized
        case .low: return "conservative.aggressive_desc".localized
        }
    }

    /// GF 값 포맷 문자열: "40/80", "30/70", "70/85"
    var gfDisplayString: String {
        "\(Int(gfLow * 100))/\(Int(gfHigh * 100))"
    }
}

enum DepthUnit: String, Codable, CaseIterable {
    case meters = "m"
    case feet = "피트"

    var localizedName: String {
        switch self {
        case .meters:
            return "unit.meters".localized
        case .feet:
            return "unit.feet".localized
        }
    }

    var symbol: String {
        switch self {
        case .meters: return "m"
        case .feet:   return "ft"
        }
    }
}

enum TemperatureUnit: String, Codable, CaseIterable {
    case celsius = "°C"
    case fahrenheit = "°F"

    var symbol: String {
        switch self {
        case .celsius:    return "°C"
        case .fahrenheit: return "°F"
        }
    }
}

enum PressureUnit: String, Codable, CaseIterable {
    case bar = "bar"
    case psi = "psi"
}

enum VolumeUnit: String, Codable, CaseIterable {
    case liters = "L"
    case cubicFeet = "제곱 피트"

    var localizedName: String {
        switch self {
        case .liters:
            return "unit.liters".localized
        case .cubicFeet:
            return "unit.cubic_feet".localized
        }
    }
}

// MARK: - Watch Display Customization

/// 다이빙 화면에 표시 가능한 데이터 필드
enum DiveDataField: String, Codable, CaseIterable, Identifiable {
    case depth          // 현재 수심 (히어로 전용)
    case maxDepth       // 최대 수심
    case avgDepth       // 평균 수심
    case ndl            // 무감압 한계 시간
    case diveTime       // 다이빙 경과 시간
    case waterTemp      // 수온
    case ascentRate     // 상승 속도
    case heartRate      // 심박수
    case tissueLoad     // 조직 포화도
    case safetyStop     // 안전 정지 카운트다운
    case gf             // Gradient Factor

    var id: String { rawValue }

    /// 안전 필수 필드 — 푸터에서 제거 불가
    var isSafetyCritical: Bool {
        [.depth, .ndl, .diveTime].contains(self)
    }

    /// 하단 카드 / MAX 링에 배치 가능한 필드 (스쿠버)
    static var bottomCardAvailable: [DiveDataField] {
        allCases.filter { ![.depth, .ndl, .ascentRate].contains($0) }
    }

    /// 하위 호환용
    static var footerAvailable: [DiveDataField] { bottomCardAvailable }
    static var statsAvailable: [DiveDataField] { bottomCardAvailable }

    /// 필드 이름 (로컬라이제이션 키)
    var localizationKey: String {
        switch self {
        case .depth: return "display.field.depth"
        case .maxDepth: return "display.field.max_depth"
        case .avgDepth: return "display.field.avg_depth"
        case .ndl: return "display.field.ndl"
        case .diveTime: return "display.field.dive_time"
        case .waterTemp: return "display.field.water_temp"
        case .ascentRate: return "display.field.ascent_rate"
        case .heartRate: return "display.field.heart_rate"
        case .tissueLoad: return "display.field.tissue_load"
        case .safetyStop: return "display.field.safety_stop"
        case .gf: return "display.field.gf"
        }
    }

    var localizedName: String {
        NSLocalizedString(localizationKey, comment: "")
    }
}

/// 다이빙 화면 레이아웃 스타일 (하위 호환용 — v2에서 미사용)
enum DisplayLayoutStyle: String, Codable, CaseIterable, Identifiable {
    case gauge, minimal, technical
    var id: String { rawValue }
    var footerFieldCount: Int { 3 }
    var heroFontSize: CGFloat { 86 }
    var localizationKey: String { "display.layout.\(rawValue)" }
    var localizedName: String { NSLocalizedString(localizationKey, comment: "") }
}

/// 색상 테마 (하위 호환용 — v2에서 미사용, 커스텀 액센트 색상으로 대체)
///
/// 2.2 (오너 결정 2026-09-28 추가 결정 5): **2.2(154)의 다섯 값으로 되돌렸다.** 155는 Datum(§1.6)을 이유로 classicDark 하나로
///   줄이고 모든 값을 classicDark로 읽었지만, 워치 Datum 클래식이 꺼진 롤백 경로는 154와 같아야 한다. 어떤 팔레트로 그릴지는
///   저장값이 아니라 DatumClassicGate가 정한다(DiveColorTheme.theme(for:) — 켜지면 classicDark). 이 값은
///   `WatchDisplayConfig.colorTheme`으로 영속되고 WatchConnectivity로 오가므로 155의 관대한 디코더는 남긴다(아이폰 Models.swift의
///   같은 열거형도 같다):
///   · 디코드는 **던지지 않는다** — 아는 다섯 원시값은 제 값으로, 모르는 문자열(미래 빌드)·문자열이 아닌 값은 classicDark로.
///     여기서 던지면 WatchDisplayConfig → AppSettings 디코드 전체가 실패해 GF·ppO₂까지 기본값으로 돌아간다(v1.1.2 결함과 같은 모양).
///   · 인코드는 제 원시값 — 154 이전 빌드의 합성 열거형도 다섯 값을 모두 안다(섞인 페어링에서 디코드가 실패하지 않는다).
///   `DisplayColorThemeLegacyDecodeTests`(두 타깃)가 옛 JSON으로 고정한다.
enum DisplayColorTheme: String, CaseIterable, Identifiable {
    case classicDark, oceanBlue, garminStyle, mk3iStyle, highContrast
    var id: String { rawValue }
    var localizationKey: String { "display.theme.\(rawValue)" }
    var localizedName: String { NSLocalizedString(localizationKey, comment: "") }
}

extension DisplayColorTheme: Codable {
    init(from decoder: Decoder) throws {
        // 아는 값은 제 값으로, 그 밖(미래의 값·잘못된 형)은 classicDark — 던지지 않는다.
        let raw = try? decoder.singleValueContainer().decode(String.self)
        self = raw.flatMap(DisplayColorTheme.init(rawValue:)) ?? .classicDark
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// 경고 표시 방식
enum AlertDisplayStyle: String, Codable, CaseIterable, Identifiable {
    case vibrationOnly  // 진동만
    case colorFlash     // 색상 깜빡임
    case textBanner     // 텍스트 배너
    case all            // 전체 (진동 + 색상 + 배너)

    var id: String { rawValue }

    var localizationKey: String {
        switch self {
        case .vibrationOnly: return "display.alert.vibration"
        case .colorFlash: return "display.alert.color_flash"
        case .textBanner: return "display.alert.text_banner"
        case .all: return "display.alert.all"
        }
    }

    var localizedName: String {
        NSLocalizedString(localizationKey, comment: "")
    }
}

// MARK: - WatchDisplayTheme — 큐레이션 프리셋

/// 시인성 검증된 색상 조합 — 자유 색 직접 변경 시 `.custom`으로 전환
enum WatchDisplayTheme: String, Codable, CaseIterable, Identifiable {
    case classicDark
    case ocean
    case sunset
    case nightDive
    case tech
    case highContrast
    case custom

    var id: String { rawValue }

    var localizationKey: String {
        switch self {
        case .classicDark:  return "display.theme.classic_dark"
        case .ocean:        return "display.theme.ocean"
        case .sunset:       return "display.theme.sunset"
        case .nightDive:    return "display.theme.night_dive"
        case .tech:         return "display.theme.tech"
        case .highContrast: return "display.theme.high_contrast"
        case .custom:       return "display.theme.custom"
        }
    }

    var localizedName: String { NSLocalizedString(localizationKey, comment: "") }

    /// 프리셋 색상 (accent, depth, maxRing). `.custom`이면 nil
    var preset: (accent: (Double, Double, Double),
                 depth: (Double, Double, Double),
                 maxRing: (Double, Double, Double))? {
        switch self {
        case .classicDark:
            return ((0.20, 0.77, 0.82), (1.00, 1.00, 1.00), (1.00, 0.55, 0.00))
        case .ocean:
            return ((0.10, 0.70, 0.85), (0.70, 0.95, 1.00), (0.30, 0.85, 0.90))
        case .sunset:
            return ((1.00, 0.55, 0.20), (1.00, 0.95, 0.85), (1.00, 0.75, 0.30))
        case .nightDive:
            return ((0.85, 0.15, 0.15), (0.95, 0.55, 0.45), (1.00, 0.40, 0.20))
        case .tech:
            return ((0.85, 0.85, 0.90), (1.00, 1.00, 1.00), (0.65, 0.85, 1.00))
        case .highContrast:
            return ((1.00, 0.92, 0.10), (1.00, 1.00, 1.00), (1.00, 0.40, 0.10))
        case .custom:
            return nil
        }
    }
}

/// Watch 다이빙 화면 커스터마이제이션 설정 (v2)
struct WatchDisplayConfig: Codable, Equatable {
    var version: Int = 2

    // ── 하단 카드 3슬롯 ──
    var bottomCardFields: [DiveDataField] = [.diveTime, .avgDepth, .waterTemp]

    // ── MAX 링 표시 필드 ──
    var maxRingField: DiveDataField = .maxDepth

    // ── 큐레이션 프리셋 ──
    var theme: WatchDisplayTheme = .classicDark

    // ── 액센트 색상 (RGB) — 헤더/라벨용 ──
    var accentRed: Double = 0.20
    var accentGreen: Double = 0.77
    var accentBlue: Double = 0.82

    // ── 개별 색상 (RGB) — 각 요소별 커스텀 ──
    // 수심 숫자 색상 (기본: 흰색)
    var depthColorR: Double = 1.0
    var depthColorG: Double = 1.0
    var depthColorB: Double = 1.0
    // MAX 링 색상 (기본: 주황)
    var maxRingColorR: Double = 1.0
    var maxRingColorG: Double = 0.55
    var maxRingColorB: Double = 0.0

    // ── 경고 스타일 ──
    var alertStyle: AlertDisplayStyle = .all

    // ── v5 n (2026-05-28): 사용자 선택형 다이빙 화면 디자인 ──
    // false (기본): V5 새 디자인 (시안 정합, 큰 폰트, 미니멀)
    // true: 기존 V4 디자인 (4 카드 그리드)
    var useLegacyDiveLayout: Bool = false

    // ── 2.2 (lane D): 테크니컬(V5) 히어로 하단 바 3칸 — 기본값은 종전 바(수온·경과시간·가스) 그대로 ──
    //   안전 격자(수심·NDL·TTS·STOP AT·ASC RATE·알람 칩·감압)는 고정이라 여기 선택지가 없다(TechnicalBarSlot).
    //   경과시간은 정확히 한 번 들어간다 — 뺄 수 없고 자리만 고른다(TechnicalBarSlot.normalized, V5에서 바텀타임은 이 바에만 있다).
    //   다이빙·Ready·복구 창 중 도착한 변경은 다른 표시 설정과 같이 pendingDisplayConfig로 미뤄 세션 종료 후 적용한다.
    var technicalBarSlots: [TechnicalBarSlot] = TechnicalBarSlot.defaultSlots

    var modifiedDate: Date = Date()

    // 하위 호환용 (v1 디코딩 시 사용)
    var layoutStyle: DisplayLayoutStyle = .gauge
    var colorTheme: DisplayColorTheme = .classicDark
    var footerFields: [DiveDataField] = [.ndl, .maxDepth, .waterTemp]
    var statsFields: [DiveDataField] = [.avgDepth, .maxDepth, .ascentRate, .waterTemp, .heartRate, .safetyStop]

    static let `default` = WatchDisplayConfig()

    /// 안전 제약 적용
    func validated() -> WatchDisplayConfig {
        var config = self
        config.version = 2

        let allowed = DiveDataField.bottomCardAvailable
        config.bottomCardFields = config.bottomCardFields.filter { allowed.contains($0) }
        let defaults: [DiveDataField] = [.diveTime, .avgDepth, .waterTemp, .maxDepth, .heartRate, .gf]
        while config.bottomCardFields.count < 3 {
            if let next = defaults.first(where: { !config.bottomCardFields.contains($0) }) {
                config.bottomCardFields.append(next)
            } else { break }
        }
        if config.bottomCardFields.count > 3 {
            config.bottomCardFields = Array(config.bottomCardFields.prefix(3))
        }

        if !allowed.contains(config.maxRingField) {
            config.maxRingField = .maxDepth
        }

        // 2.2 (lane D): 하단 바는 정확히 3칸, 같은 값 중복 없음(.none 제외), 경과시간 정확히 한 번.
        config.technicalBarSlots = TechnicalBarSlot.normalized(config.technicalBarSlots)

        config.accentRed = max(0, min(1, config.accentRed))
        config.accentGreen = max(0, min(1, config.accentGreen))
        config.accentBlue = max(0, min(1, config.accentBlue))
        config.depthColorR = max(0, min(1, config.depthColorR))
        config.depthColorG = max(0, min(1, config.depthColorG))
        config.depthColorB = max(0, min(1, config.depthColorB))
        config.maxRingColorR = max(0, min(1, config.maxRingColorR))
        config.maxRingColorG = max(0, min(1, config.maxRingColorG))
        config.maxRingColorB = max(0, min(1, config.maxRingColorB))

        return config
    }
}

extension WatchDisplayConfig {
    /// 액센트 색상 (SwiftUI Color)
    var accentColor: Color {
        Color(red: accentRed, green: accentGreen, blue: accentBlue)
    }
    /// 수심 숫자 색상
    var depthColor: Color {
        Color(red: depthColorR, green: depthColorG, blue: depthColorB)
    }
    /// MAX 링 색상
    var maxRingColor: Color {
        Color(red: maxRingColorR, green: maxRingColorG, blue: maxRingColorB)
    }

    /// 프리셋 적용 — accent/depth/maxRing 한 번에 갱신
    mutating func applyTheme(_ theme: WatchDisplayTheme) {
        self.theme = theme
        guard let p = theme.preset else { return }
        accentRed = p.accent.0;   accentGreen = p.accent.1;   accentBlue = p.accent.2
        depthColorR = p.depth.0;  depthColorG = p.depth.1;    depthColorB = p.depth.2
        maxRingColorR = p.maxRing.0; maxRingColorG = p.maxRing.1; maxRingColorB = p.maxRing.2
    }

    /// 사용자가 색을 직접 만지면 호출 — 현재 테마가 비-custom이면 .custom으로 전환
    mutating func markCustomIfNeeded() {
        if theme != .custom { theme = .custom }
    }

    // v1.1.2 (2026-06): 마이그레이션-안전 디코더.
    //   extension에 두는 이유: 본체에 init을 정의하면 멤버와이즈 init(= WatchDisplayConfig(),
    //   static let default가 의존)이 사라짐. 전 필드 decodeIfPresent — 향후 새 필드를 추가해도
    //   합성 디코더처럼 keyNotFound로 throw하지 않는다. WatchDisplayConfig는 AppSettings에
    //   중첩돼 있어, 여기서 throw하면 AppSettings.init(from:)이 통째로 실패 → 업그레이드 시
    //   conservativeLevel(GF)·ppO2 등 모든 설정이 기본값으로 초기화되던 문제를 막는다.
    //   인코딩/ CodingKeys는 합성 그대로(전 필드 영속).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version          = try c.decodeIfPresent(Int.self, forKey: .version) ?? 2
        bottomCardFields = try c.decodeIfPresent([DiveDataField].self, forKey: .bottomCardFields) ?? [.diveTime, .avgDepth, .waterTemp]
        maxRingField     = try c.decodeIfPresent(DiveDataField.self, forKey: .maxRingField) ?? .maxDepth
        theme            = try c.decodeIfPresent(WatchDisplayTheme.self, forKey: .theme) ?? .classicDark
        accentRed        = try c.decodeIfPresent(Double.self, forKey: .accentRed) ?? 0.20
        accentGreen      = try c.decodeIfPresent(Double.self, forKey: .accentGreen) ?? 0.77
        accentBlue       = try c.decodeIfPresent(Double.self, forKey: .accentBlue) ?? 0.82
        depthColorR      = try c.decodeIfPresent(Double.self, forKey: .depthColorR) ?? 1.0
        depthColorG      = try c.decodeIfPresent(Double.self, forKey: .depthColorG) ?? 1.0
        depthColorB      = try c.decodeIfPresent(Double.self, forKey: .depthColorB) ?? 1.0
        maxRingColorR    = try c.decodeIfPresent(Double.self, forKey: .maxRingColorR) ?? 1.0
        maxRingColorG    = try c.decodeIfPresent(Double.self, forKey: .maxRingColorG) ?? 0.55
        maxRingColorB    = try c.decodeIfPresent(Double.self, forKey: .maxRingColorB) ?? 0.0
        alertStyle       = try c.decodeIfPresent(AlertDisplayStyle.self, forKey: .alertStyle) ?? .all
        useLegacyDiveLayout = try c.decodeIfPresent(Bool.self, forKey: .useLegacyDiveLayout) ?? false
        // 2.2 (lane D): 키가 없으면(2.1 이전 저장본·구버전 아이폰) 종전 바. 문자열로 읽어 모르는 값(더 새 빌드의 선택지)은
        //   비움으로 바꾼다 — 여기서 throw하면 AppSettings 전체 디코드가 실패해 GF·ppO₂까지 기본값이 된다.
        technicalBarSlots = TechnicalBarSlot.decodeTolerant(try? c.decodeIfPresent([String].self, forKey: .technicalBarSlots))
        modifiedDate     = try c.decodeIfPresent(Date.self, forKey: .modifiedDate) ?? Date()
        layoutStyle      = try c.decodeIfPresent(DisplayLayoutStyle.self, forKey: .layoutStyle) ?? .gauge
        colorTheme       = try c.decodeIfPresent(DisplayColorTheme.self, forKey: .colorTheme) ?? .classicDark
        footerFields     = try c.decodeIfPresent([DiveDataField].self, forKey: .footerFields) ?? [.ndl, .maxDepth, .waterTemp]
        statsFields      = try c.decodeIfPresent([DiveDataField].self, forKey: .statsFields) ?? [.avgDepth, .maxDepth, .ascentRate, .waterTemp, .heartRate, .safetyStop]
    }
}

// MARK: - App Settings

struct AppSettings: Codable {
    var diveMode: DiveMode = .scuba
    var freediveDiscipline: FreediveDiscipline = .depth   // v1.2: 프리다이빙 세부 종목 (freedive 모드일 때만 사용)
    var freediveSettings: FreediveSettings = FreediveSettings()  // v1.2: 프리다이빙 알람/목표
    var conservativeLevel: ConservativeLevel = .normal  // v5 r (2026-05-29): 안전 기본값(40/80)
    var ppO2Dive: Double = 1.40
    var ppO2Deco: Double = 1.60

    var depthUnit: DepthUnit = .meters
    var temperatureUnit: TemperatureUnit = .celsius
    var pressureUnit: PressureUnit = .bar
    var volumeUnit: VolumeUnit = .liters

    var targetDiveTime: Int = 60
    var targetDepth: Double = 30.0
    var decoTimeRemaining: Int = 10
    var minTemperature: Double = 10.0
    /// v2.2 (cns 레인, 오너 결정 2026-09-27 §3): CNS 80 % **사전 경고**의 진동·소리를 낼 것인가(기본 켬).
    ///   80 %는 DiveCore의 보수적 사전 경고 임계다 — 독성 경계가 아니다. 끄면 햅틱만 빠지고 칩·주황 값은 남는다.
    ///   100 % 치명은 이 설정과 무관하다: 시각은 끌 수 없고 치명 햅틱은 항상 켜져 있다(숨기는 설정을 만들지 않는다).
    ///   아이폰 ↔ 워치 설정 페이로드로 동기화된다(다른 알람 설정과 같다). CloudKit 필드가 아니다.
    var cnsCautionAlertEnabled: Bool = true

    var enableLiveActivity: Bool = true
    var enableHealthKit: Bool = true

    // 해수/담수 선택 (수심 밀도 보정)
    var waterType: DiveWaterType = .saltwater

    // Watch 다이빙 화면 커스터마이제이션
    var watchDisplayConfig: WatchDisplayConfig = .default

    // MARK: - Backward-compatible Codable

    private enum CodingKeys: String, CodingKey {
        case diveMode, conservativeLevel, ppO2Dive, ppO2Deco
        case depthUnit, temperatureUnit, pressureUnit, volumeUnit
        case targetDiveTime, targetDepth, decoTimeRemaining, minTemperature
        case cnsCautionAlertEnabled   // v2.2 (cns 레인)
        case enableLiveActivity, enableHealthKit
        case waterType
        case watchDisplayConfig
        case freediveDiscipline, freediveSettings   // v1.2
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.diveMode = try container.decodeIfPresent(DiveMode.self, forKey: .diveMode) ?? .scuba
        // v2.0 (P2): 미지의 rawValue(예: 신버전의 새 종목)가 와도 throw로 설정 JSON 전체가 거부되지 않게
        //   try? 폴백 — 단계적(워치/아이폰 비동시) 업데이트에서 설정 동기화가 실패하던 문제 방지.
        self.freediveDiscipline = (try? container.decodeIfPresent(FreediveDiscipline.self, forKey: .freediveDiscipline)) ?? .depth
        self.freediveSettings = try container.decodeIfPresent(FreediveSettings.self, forKey: .freediveSettings) ?? FreediveSettings()
        self.conservativeLevel = try container.decodeIfPresent(ConservativeLevel.self, forKey: .conservativeLevel) ?? .normal
        self.ppO2Dive = try container.decodeIfPresent(Double.self, forKey: .ppO2Dive) ?? 1.40
        self.ppO2Deco = try container.decodeIfPresent(Double.self, forKey: .ppO2Deco) ?? 1.60
        self.depthUnit = try container.decodeIfPresent(DepthUnit.self, forKey: .depthUnit) ?? .meters
        self.temperatureUnit = try container.decodeIfPresent(TemperatureUnit.self, forKey: .temperatureUnit) ?? .celsius
        self.pressureUnit = try container.decodeIfPresent(PressureUnit.self, forKey: .pressureUnit) ?? .bar
        self.volumeUnit = try container.decodeIfPresent(VolumeUnit.self, forKey: .volumeUnit) ?? .liters
        self.targetDiveTime = try container.decodeIfPresent(Int.self, forKey: .targetDiveTime) ?? 60
        self.targetDepth = try container.decodeIfPresent(Double.self, forKey: .targetDepth) ?? 30.0
        self.decoTimeRemaining = try container.decodeIfPresent(Int.self, forKey: .decoTimeRemaining) ?? 10
        self.minTemperature = try container.decodeIfPresent(Double.self, forKey: .minTemperature) ?? 10.0
        // v2.2 (cns 레인): 2.2 이전 설정 JSON(키 없음)과 구 빌드 페이로드는 켬 — decodeIfPresent(CLAUDE.md 규칙).
        self.cnsCautionAlertEnabled = try container.decodeIfPresent(Bool.self, forKey: .cnsCautionAlertEnabled) ?? true
        self.enableLiveActivity = try container.decodeIfPresent(Bool.self, forKey: .enableLiveActivity) ?? true
        self.enableHealthKit = try container.decodeIfPresent(Bool.self, forKey: .enableHealthKit) ?? true
        self.waterType = try container.decodeIfPresent(DiveWaterType.self, forKey: .waterType) ?? .saltwater
        self.watchDisplayConfig = try container.decodeIfPresent(WatchDisplayConfig.self, forKey: .watchDisplayConfig) ?? .default
    }
}

nonisolated struct TankConfig: Codable, Equatable {   // v2.0 (감사): 아이폰 사본과 동일 — 기본값 판별용   // v1.1.6+: 순수 값 타입 — nonisolated로 DiveLogRecord 등 nonisolated Codable 컨텍스트에서 경고 없이 사용(Swift 6 대비, 다른 값 타입과 동일 패턴)
    var tankType: TankType = .air
    var volumeLiters: Double = 12.0
    var startBar: Double = 200.0
    var oxygenPercent: Int = 21

    enum TankType: String, Codable, CaseIterable {
        case air = "공기"
        case nitrox = "나이트록스"

        var localizedName: String {
            switch self {
            case .air:
                return "gas.air".localized
            case .nitrox:
                return "gas.nitrox".localized
            }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case tankType
        case volumeLiters
        case startBar
        case oxygenPercent
    }

    private static let airOxygenPercent = 21
    private static let nitroxRange = 22...40

    private static func sanitizeOxygenPercent(_ value: Int, for tankType: TankType) -> Int {
        switch tankType {
        case .air:
            return airOxygenPercent
        case .nitrox:
            return min(max(value, nitroxRange.lowerBound), nitroxRange.upperBound)
        }
    }

    init(tankType: TankType = .air, volumeLiters: Double = 12.0, startBar: Double = 200.0, oxygenPercent: Int = 21) {
        self.tankType = tankType
        self.volumeLiters = volumeLiters
        self.startBar = startBar
        self.oxygenPercent = Self.sanitizeOxygenPercent(oxygenPercent, for: tankType)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.tankType = try container.decodeIfPresent(TankType.self, forKey: .tankType) ?? .air
        self.volumeLiters = try container.decodeIfPresent(Double.self, forKey: .volumeLiters) ?? 12.0
        self.startBar = try container.decodeIfPresent(Double.self, forKey: .startBar) ?? 200.0
        let decodedO2 = try container.decodeIfPresent(Int.self, forKey: .oxygenPercent) ?? 21
        self.oxygenPercent = Self.sanitizeOxygenPercent(decodedO2, for: self.tankType)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        let sanitized = Self.sanitizeOxygenPercent(oxygenPercent, for: tankType)
        try container.encode(tankType, forKey: .tankType)
        try container.encode(volumeLiters, forKey: .volumeLiters)
        try container.encode(startBar, forKey: .startBar)
        try container.encode(sanitized, forKey: .oxygenPercent)
    }

    func validated() -> TankConfig {
        TankConfig(
            tankType: tankType,
            volumeLiters: volumeLiters,
            startBar: startBar,
            oxygenPercent: oxygenPercent
        )
    }
}

// MARK: - Dive Profile (NoFlyEngine 입력용)

/// 비행금지 시간 누적 계산을 위한 다이빙 프로파일
struct DiveProfile: Codable, Identifiable {
    let id: UUID
    let maxDepth: Double        // 최대 수심 (미터)
    let duration: TimeInterval  // 다이빙 시간 (초)
    let decoRequired: Bool      // 감압 정지 필요 여부
    let endTime: Date           // 다이빙 종료 시각

    init(maxDepth: Double, duration: TimeInterval, decoRequired: Bool, endTime: Date = Date()) {
        self.id = UUID()
        self.maxDepth = maxDepth
        self.duration = duration
        self.decoRequired = decoRequired
        self.endTime = endTime
    }
}

// MARK: - Dive Log Model

/// GPS 좌표 (Codable 지원)
struct DiveCoordinate: Codable, Equatable {
    var latitude: Double
    var longitude: Double
}

// MARK: - Estimated Dive Route (dead-reckoning, GPS 아님)

nonisolated struct DiveRouteSample: Codable, Equatable {
    var t: Int          // 다이브 시작 후 경과 시간 (초)
    var heading: Double // 0~360° (자북 기준, smoothed)
    var depth: Double   // m
    var dx: Double      // 입수점 기준 동쪽 누적 변위 (m)
    var dy: Double      // 입수점 기준 북쪽 누적 변위 (m)
    var activity: Double // 0~1 활동성 (accel magnitude EMA)
}

nonisolated struct DiveRouteMetrics: Codable, Equatable {
    var pathLengthM: Double
    var displacementM: Double
    var tortuosity: Double
    var avgSpeedMps: Double
    var maxSpeedMps: Double
    var activityLevel: Double
    var currentDriftBearing: Double?
    var currentDriftMps: Double?
    var patternType: ExplorationPattern
}

nonisolated enum ExplorationPattern: String, Codable, Equatable {
    case straight, loop, exploratory

    var localizationKey: String {
        switch self {
        case .straight:    return "route.pattern.straight"
        case .loop:        return "route.pattern.loop"
        case .exploratory: return "route.pattern.exploratory"
        }
    }
}

struct DiveLog: Identifiable, Codable {
    var id: UUID
    var date: Date
    var maxDepth: Double
    var avgDepth: Double
    var duration: TimeInterval
    var avgSAC: Double
    var startBar: Double
    var endBar: Double
    var tankConfig: TankConfig
    var location: String?
    var totalDives: Int

    // GPS 좌표 (입수/출수 포인트)
    var entryPoint: DiveCoordinate?
    var exitPoint: DiveCoordinate?

    // 수온 정보
    var waterTempMin: Double?
    var waterTempMax: Double?
    var waterTempAvg: Double?

    // 비행금지 시간
    var noFlyUntil: Date?

    // 다이빙 모드 (스쿠버)
    var diveMode: DiveMode?

    // CloudKit 충돌 해결용 수정 시각
    var modifiedDate: Date = Date()

    // 연결된 사진 프로젝트 ID들 (Studio 연동)
    var photoIDs: [UUID]?

    // ── Estimated Dive Route (실제 GPS 아님) ──
    var routeSamples: [DiveRouteSample]? = nil
    var routeMetrics: DiveRouteMetrics? = nil

    // ── v1.2: 프리다이빙 세션 (diveMode == .freedive 일 때만) ──
    // 세션 1개 = 이 로그 1개 안에 N개 서브잠수. 스쿠버 로그는 nil로 디코드(하위호환).
    var freediveSubDives: [FreediveSubDive]? = nil
    /// v2.0: 다이빙 중 액션 버튼으로 찍은 지점들(시간·수심). 없으면 nil — 구 로그 하위호환.
    var markers: [DiveMarker]? = nil
    /// v2.0 (오너 결정): 시작/종료 압력을 **사용자가 직접 입력**했는가.
    ///   이 앱에는 트랜스미터가 없어 종료압·소모량·SAC가 전부 추정치였고, 다이버가 실제로 읽은
    ///   SPG 값을 적을 곳이 메모 칸밖에 없었다. 사용자 값이 들어오면 SAC를 다시 계산하고
    ///   '추정' 태그를 뗀다. 입력하지 않은 로그는 그대로 추정치로 남는다.
    var pressureUserEntered: Bool? = nil

    // ── v2.0: 프리다이빙 세션 메타 (스쿠버 로그는 nil) ──
    /// 종목 태그: "CWT"/"CWTB"/"FIM"/"STA"/"DYN"/"DNF" (FreediveDiscipline.logTag)
    var freediveDiscipline: String? = nil
    /// 세션 총 수면 휴식 시간(s) = (실제 endedAt − 실제 startedAt) − duration(총 잠수시간).
    /// date=실제 세션 시작, duration=총 잠수시간과 함께 세션 시간 3요소가 전부 실측·분리 저장됨(합산-추정 금지).
    var freediveSurfaceRestTime: Double? = nil

    // ── v1.2: 다이브 시점 안전 설정/감압 여부 (정확한 과거 표시용; 옛 로그는 nil) ──
    var gfLow: Int? = nil
    var gfHigh: Int? = nil
    var decoRequired: Bool? = nil
    /// v2.2 (lane B): 산소 노출 — 종료 CNS(%, 잔류 포함)·이번 다이브 OTU. WatchConnectivity 페이로드 전용(CloudKit 필드 아님).
    var cnsPercent: Double? = nil
    var otu: Double? = nil
    /// 2.2 (lane timezone, 오너 결정 §8): 다이브 당시의 시간대(표시 전용 — date는 절대 시각 그대로).
    ///   WatchConnectivity 페이로드로 아이폰에 간다. 아이폰 DiveLog와 같은 키 이름·같은 평평한 모양이다.
    var timeZoneIdentifier: String? = nil
    var utcOffsetSeconds: Int? = nil
    var timeZoneSource: DiveTimeZoneSource? = nil
    /// v2.2 (cns 레인): ppO₂가 CNS 모델 범위(1.6 bar)를 넘은 적이 있는가 — 페이로드 전용(CloudKit 필드 아님).
    var o2ModelRangeExceeded: Bool? = nil

    private enum CodingKeys: String, CodingKey {
        case id, date, maxDepth, avgDepth, duration, avgSAC, startBar, endBar, tankConfig, location, totalDives
        case entryPoint, exitPoint, waterTempMin, waterTempMax, waterTempAvg, noFlyUntil, diveMode, modifiedDate
        case photoIDs, routeSamples, routeMetrics
        case freediveSubDives
        case markers   // v2.0
        case pressureUserEntered   // v2.0
        case freediveDiscipline, freediveSurfaceRestTime   // v2.0
        case gfLow, gfHigh, decoRequired
        case cnsPercent, otu   // v2.2 (lane B)
        case timeZoneIdentifier, utcOffsetSeconds, timeZoneSource   // 2.2 (lane timezone)
        case o2ModelRangeExceeded   // v2.2 (cns 레인)
    }

    init(
        id: UUID = UUID(),
        date: Date,
        maxDepth: Double,
        avgDepth: Double,
        duration: TimeInterval,
        avgSAC: Double,
        startBar: Double,
        endBar: Double,
        tankConfig: TankConfig,
        location: String? = nil,
        totalDives: Int = 1,
        entryPoint: DiveCoordinate? = nil,
        exitPoint: DiveCoordinate? = nil,
        waterTempMin: Double? = nil,
        waterTempMax: Double? = nil,
        waterTempAvg: Double? = nil,
        noFlyUntil: Date? = nil,
        diveMode: DiveMode? = nil,
        modifiedDate: Date = Date(),
        photoIDs: [UUID]? = nil
    ) {
        self.id = id
        self.date = date
        self.maxDepth = maxDepth
        self.avgDepth = avgDepth
        self.duration = duration
        self.avgSAC = avgSAC
        self.startBar = startBar
        self.endBar = endBar
        self.tankConfig = tankConfig
        self.location = location
        self.totalDives = totalDives
        self.entryPoint = entryPoint
        self.exitPoint = exitPoint
        self.waterTempMin = waterTempMin
        self.waterTempMax = waterTempMax
        self.waterTempAvg = waterTempAvg
        self.noFlyUntil = noFlyUntil
        self.diveMode = diveMode
        self.modifiedDate = modifiedDate
        self.photoIDs = photoIDs
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.date = try container.decode(Date.self, forKey: .date)
        self.maxDepth = try container.decode(Double.self, forKey: .maxDepth)
        self.avgDepth = try container.decodeIfPresent(Double.self, forKey: .avgDepth) ?? 0
        self.duration = try container.decode(TimeInterval.self, forKey: .duration)
        self.avgSAC = try container.decode(Double.self, forKey: .avgSAC)
        self.startBar = try container.decode(Double.self, forKey: .startBar)
        self.endBar = try container.decode(Double.self, forKey: .endBar)
        self.tankConfig = try container.decode(TankConfig.self, forKey: .tankConfig)
        self.location = try container.decodeIfPresent(String.self, forKey: .location)
        self.totalDives = try container.decodeIfPresent(Int.self, forKey: .totalDives) ?? 1
        self.entryPoint = try container.decodeIfPresent(DiveCoordinate.self, forKey: .entryPoint)
        self.exitPoint = try container.decodeIfPresent(DiveCoordinate.self, forKey: .exitPoint)
        self.waterTempMin = try container.decodeIfPresent(Double.self, forKey: .waterTempMin)
        self.waterTempMax = try container.decodeIfPresent(Double.self, forKey: .waterTempMax)
        self.waterTempAvg = try container.decodeIfPresent(Double.self, forKey: .waterTempAvg)
        self.noFlyUntil = try container.decodeIfPresent(Date.self, forKey: .noFlyUntil)
        self.diveMode = try container.decodeIfPresent(DiveMode.self, forKey: .diveMode)
        // v1.2 (2026-06 실사용 점검): 레거시(modifiedDate 도입 전) 저장본에 Date()(지금)를 합성하면
        //   몇 달 묵은 구 기기 사본이 LWW 병합(CloudKitManager.mergeLogs)에서 타 기기의 진짜 수정본을
        //   이기고 .changedKeys 재업로드로 전 기기 데이터가 옛 상태로 회귀한다. 나이를 모르는 데이터에
        //   현재 시각을 주지 않는다 — 다이브 시각(date)으로 합성(iPhone Models.swift와 동일 수정).
        self.modifiedDate = try container.decodeIfPresent(Date.self, forKey: .modifiedDate) ?? self.date
        self.photoIDs = try container.decodeIfPresent([UUID].self, forKey: .photoIDs)
        self.routeSamples = try container.decodeIfPresent([DiveRouteSample].self, forKey: .routeSamples)
        self.routeMetrics = try container.decodeIfPresent(DiveRouteMetrics.self, forKey: .routeMetrics)
        // v1.2: 프리다이브 서브잠수 — 디코드 누락 시 오프라인 큐 재디코드/디스크 왕복에서 유실됨.
        self.freediveSubDives = try container.decodeIfPresent([FreediveSubDive].self, forKey: .freediveSubDives)
        self.markers = try container.decodeIfPresent([DiveMarker].self, forKey: .markers)
        self.pressureUserEntered = try container.decodeIfPresent(Bool.self, forKey: .pressureUserEntered)
        self.freediveDiscipline = try container.decodeIfPresent(String.self, forKey: .freediveDiscipline)   // v2.0
        self.freediveSurfaceRestTime = try container.decodeIfPresent(Double.self, forKey: .freediveSurfaceRestTime)   // v2.0
        self.gfLow = try container.decodeIfPresent(Int.self, forKey: .gfLow)
        self.gfHigh = try container.decodeIfPresent(Int.self, forKey: .gfHigh)
        self.decoRequired = try container.decodeIfPresent(Bool.self, forKey: .decoRequired)
        self.cnsPercent = try container.decodeIfPresent(Double.self, forKey: .cnsPercent)   // v2.2 (lane B)
        self.otu = try container.decodeIfPresent(Double.self, forKey: .otu)
        // 2.2 (lane timezone): 구 빌드 큐·백업 JSON엔 키가 없다 → nil. 출처는 관대하게(모르는 값 = nil, 던지지 않는다).
        self.timeZoneIdentifier = try? container.decodeIfPresent(String.self, forKey: .timeZoneIdentifier)
        self.utcOffsetSeconds = try? container.decodeIfPresent(Int.self, forKey: .utcOffsetSeconds)
        self.timeZoneSource = DiveTimeZoneSource.tolerant(try? container.decodeIfPresent(String.self, forKey: .timeZoneSource))
        self.o2ModelRangeExceeded = try container.decodeIfPresent(Bool.self, forKey: .o2ModelRangeExceeded)   // v2.2 (cns 레인)
    }

    // v1.1.7 (감사): 구 calculateNoFlyTime(>30m→24h 규칙) 삭제 — 호출부 0. 비행금지의 단일 소스는
    //   NoFlyEngine.noFlyHours(DAN 12/18/24h 티어)다. 여기 두면 'DAN 계산'으로 오인 재사용될 수 있어 제거.
}
